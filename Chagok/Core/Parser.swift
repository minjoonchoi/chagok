import Foundation

struct Notice: Sendable {
    var title = ""
    var subtitle = ""
    var body = ""
    var source = "단축어"
    var time: Date?
    var eventKey: String?
    var text: String { [title, subtitle, body].joined(separator: "\n") }
}

enum Parser {
    static func normalize(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    static func safe(_ s: String) -> String {
        // Never persist long identifiers, including numbers split into groups.
        s.replacingOccurrences(of: #"(?:[0-9*•xX][- .]?){6,}"#, with: "•••", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func classify(_ name: String, _ rules: [String: String]) -> String {
        let key = normalize(name)
        if !key.isEmpty, let special = rules[key] { return special }
        let defaults = [
            ("카페", ["커피", "카페", "스타벅스", "투썸", "coffee"]),
            ("식비", ["식당", "김밥", "푸드", "치킨", "배달", "분식", "국밥", "버거"]),
            ("장보기", ["마트", "슈퍼", "홈플러스", "코스트코"]),
            ("교통", ["택시", "버스", "티머니", "주차", "주유"]),
            ("육아·돌봄", ["유치원", "어린이집", "돌봄"]),
            ("의료", ["병원", "약국", "의원"]), ("보험", ["보험"]),
            ("주거·통신", ["관리비", "통신", "전기요금"]), ("구독", ["넷플릭스", "디즈니", "멜론"]),
        ]
        return defaults.first { $0.1.contains(where: key.contains) }?.0 ?? "미분류"
    }
    private static let price = #"(?<![\d.,])(?:\d{1,3}(?:,\d{3})+|\d+)\s*원|₩\s*[\d,]+"#
    private static let noise = #"(?:남은\s*)?(?:잔액|한도|누적|잔고|이용가능액|이용가능금액|가용금액|총사용액)[^\d\n]{0,14}[\d,]+\s*원?"#
    static func parse(_ notice: Notice, prefs: Preferences, now: Date) -> Entry? {
        let text = notice.text.precomposedStringWithCanonicalMapping
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        guard
            !matches(
                #"(?i)인증|비밀번호|보안코드|verification|one.time.password|광고|거절|실패|예정|결제\s*요청|한도\s*초과|승인\s*불가|OTP|송금\s*요청|취소\s*요청"#
            )
        else { return nil }
        let refund = matches("취소|환불")
        let internalMove = matches(#"내\s*계좌\s*(?:간|로)|카드\s*대금|카드값"#)
        let incoming = matches("입금|급여|월급|받았습니다")
        let payment = matches(#"승인|결제|일시불|할부|구매|자동\s*납부"#)
        let transfer = matches("송금|이체|출금|보냈|보내기")
        guard refund || internalMove || incoming || payment || transfer else { return nil }
        let clean = text.replacingOccurrences(
            of: #"(?:이용\s*)?한도\s*잔여액"#, with: "한도", options: .regularExpression
        )
        .replacingOccurrences(of: noise, with: "", options: .regularExpression)
        let hits = clean.matches(of: #/(?:\d{1,3}(?:,\d{3})+|\d+)\s*원|₩\s*[\d,]+/#).filter { match in
            guard match.range.lowerBound > clean.startIndex else { return true }
            let previous = clean[clean.index(before: match.range.lowerBound)]
            return !previous.isNumber && previous != "." && previous != ","
        }
        let amounts = Set(
            hits.compactMap { Int64($0.0.filter(\.isNumber)) }.filter { $0 > 0 && $0 <= .limit })
        let foreign = matches(#"(?i)USD|EUR|JPY|달러|\$|유로|엔화"#)
        guard !hits.isEmpty || foreign || matches(#"금액\s*비공개|금액\s*\*+"#) else { return nil }
        let amount = amounts.count == 1 ? amounts.first : nil
        let kind: Kind =
            refund ? .refund : internalMove ? .transfer : incoming ? .income : payment ? .expense : .transfer
        let stripped = clean.replacingOccurrences(
            of: BankAccount.mask, with: " ", options: .regularExpression)
        let name = merchant(in: stripped, source: notice.source)
        let transaction = transactionTime(in: clean, relativeTo: notice.time ?? now)
        let source = safe(String(notice.source.prefix(40)))
        var row = Entry(
            author: prefs.author, date: transaction ?? notice.time ?? now, received: now,
            estimated: transaction == nil && notice.time == nil, kind: kind, amount: amount, merchant: name,
            category: classify(name, prefs.rules), source: source, eventKey: notice.eventKey)
        if text.contains("카드") { row.method = "카드" }
        if amount == nil {
            row.review = .amount
        } else if refund {
            row.review = .refund
        } else if kind == .transfer && !internalMove {
            row.review = .transfer
        } else if incoming && !matches("급여|월급") {
            row.review = .incoming
        } else if name.isEmpty && kind == .expense {
            row.review = .merchant
        }
        if row.review == .transfer || row.review == .incoming {
            row.move = Movement(
                incoming: row.review == .incoming, account: BankAccount.detect(text, source: source))
        }
        return row
    }
    private static func transactionTime(in text: String, relativeTo received: Date) -> Date? {
        guard
            let hit = text.firstMatch(
                of: #/(?:^|[^\d])(\d{1,2})[/.](\d{1,2})\s+(\d{1,2}):(\d{2})(?:[^\d]|$)/#),
            let m = Int(hit.1), let d = Int(hit.2), let h = Int(hit.3), let min = Int(hit.4),
            h < 24, min < 60
        else { return nil }
        let c = Seoul.calendar
        let y = c.component(.year, from: received)
        for year in [y, y - 1] {
            let fields = DateComponents(year: year, month: m, day: d, hour: h, minute: min)
            if let date = c.date(from: fields), c.date(date, matchesComponents: fields),
                date <= received, received.timeIntervalSince(date) < 7 * 86400
            {
                return date
            }
        }
        return nil
    }
    private static func merchant(in text: String, source: String) -> String {
        var value = text
        let removals = [
            #"\[[^\]\n]*\]"#, #"(?:승인번호|계좌번호|인증번호)\s*[:：]?\s*[\d-]+"#,
            price, #"(?:\d{4}[-/.])?\d{1,2}[/.:]\d{1,2}(?:[/.:]\d{1,2})?"#,
            #"(?:현대|삼성|신한|국민|롯데|하나|우리|가상|KB|NH)?카드|카카오뱅크|토스뱅크|카드사|은행알림"#,
            #"(?:자동\s*(?:이체|출금|납부|결제)|정기\s*결제|결제|송금|출금|이체|입금|승인|환불|취소|구매|보냈|받았)(?:했어요|됐어요|했습니다|되었습니다|습니다|완료|됨)?"#,
            #"일시불|\d+개월|할부|가맹점|사용처|금액|부분|알림|통지|안내|완료|되었어요|했어요|하였습니다|국내|해외|내역|대금|님께"#,
            #"(?<![가-힣])(?:을|를|이|가|원|되었습니다|했습니다|했어요|입니다)(?![가-힣])"#,
            #"(?:에서|에게|으로|한테)(?=\s|$)"#, #"\S*\*+\S*|[\d-]{4,}"#,
        ]
        for pattern in removals {
            value = value.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        for part in value.components(separatedBy: .newlines) {
            let s = part.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            if s.contains(where: \.isLetter), normalize(s) != normalize(source),
                !["토스", "은행", "알림", "결제알림", "알려드려요"].contains(s), s.count <= 36
            {
                return safe(s)
            }
        }
        return ""
    }
}
