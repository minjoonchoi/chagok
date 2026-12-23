import Foundation

struct Notice: Sendable {
    var title = ""
    var subtitle = ""
    var body = ""
    var source = "단축어"
    var time: Date?
    var eventKey: String?
    // A model veto applies only to the additional, low-evidence formats below.
    var informationOnly = false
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
    static func screeningInput(_ notice: Notice, now: Date) -> ProposalInput? {
        guard let candidate = parse(notice, prefs: Preferences(), now: now, screeningOnly: true) else { return nil }
        return ProposalInput(candidate)
    }

    static func parse(_ notice: Notice, prefs: Preferences, now: Date, screeningOnly: Bool = false) -> Entry? {
        let original = notice.text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"\p{Cf}"#, with: "", options: .regularExpression)
        guard
            original.range(
                of:
                    #"(?i)인\s*증|비밀\s*번호|보안\s*(?:코드|번호)|일회용|확인\s*코드|passcode|cvc|cvv|로그인|verification|one.time.password|광고|OTP|거절|실패|한도\s*초과|승인\s*불가"#,
                options: .regularExpression) == nil
        else { return nil }
        // Remove only separate reward clauses, never a scheduled payment or refusal.
        let text = original.replacingOccurrences(
            of: #"(?i)\bKRW\s*(?=\d)"#, with: "₩", options: .regularExpression
        )
        .replacingOccurrences(of: #"(?i)([\d,]+)\s*KRW\b"#, with: "$1원", options: .regularExpression)
        .replacingOccurrences(
            of: #"(?:^|[.!·\n])\s*(?:캐시백|포인트|적립금)[^.!·\n]{0,35}예정[가-힣]*"#, with: " ",
            options: .regularExpression
        )
        .replacingOccurrences(of: noise, with: " ", options: .regularExpression)
        .replacingOccurrences(
            of:
                #"(?:[\d,]+\s*원(?:이|을)?\s*)?(?:포인트\s*)?적립\s*(?:될\s*)?예정(?:이에요|입니다)?(?:\s*[:：]?\s*[\d,]+\s*원)?"#,
            with: " ", options: .regularExpression)
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        guard
            !matches(
                #"예정|결제\s*요청|송금\s*요청|취소\s*요청|결제일\s*안내|청구\s*안내"#
            )
        else { return nil }
        // A price in a hypothetical offer, bill summary or payment request isn't a transaction.
        if matches(#"결제(?:하시면|하면|\s*시(?:에|\s|$))|구매(?:하시면|하면)|승인\s*요청|결제\s*대기|송금\s*대기|입금\s*요청|예약\s*(?:접수|등록)|결제해\s*주세요|결제\s*유도"#)
            && !matches(#"(?:승인|결제|취소|출금|환불)\s*(?:완료|됐어요|되었습니다)"#) { return nil }
        if matches(#"(?:이번\s*달|이달|이번\s*주|월간|누적|총)\s*(?:카드\s*)?(?:이용|결제|지출|사용|소비|입금|출금)\s*(?:금액|합계|내역|액|총액|요약)|(?:결제|사용|소비)\s*리포트"#)
            && !matches(#"승인|일시불|취소|환불|결제\s*완료"#) { return nil }
        let refund = matches("취소|환불")
        let internalMove = matches(#"내\s*계좌\s*(?:간|로)|카드\s*대금|카드값"#)
        let incoming = matches(#"입금|급여|월급|받았습니다|받았어요|님이[^\n]{0,36}보냈|들어왔어요"#)
        let payment = matches(#"승인|결제|일시불|할부|구매|자동\s*납부|썼어요|사용했|지불했|이용했"#)
        let transfer = matches("송금|이체|출금|보냈|보내기|빠져나갔")
        let uncertain = !(refund || internalMove || incoming || payment || transfer)
        if uncertain {
            guard !matches(#"예상|예고|가능|예정|포인트|적립|준비|요청|대출|혜택|쿠폰|할인받|이벤트|안내|명세서|이번\s*달|총\s*사용|이용\s*한도|잔액|잔고|적립금|포인트|추천|청구서|받으세요"#) else { return nil }
            // Preserve existing candidates without waiting on a model. Only screen new
            // formats with a transaction marker or a time-stamped card/merchant line.
            let familiar = matches(#"(?:에서|에게|으로|한테|님이|출금액|이용액|지출|지급|인출|납부|차감|정산|지불|매입|빠졌|사용액|거래완료|결제처|빠져갔|빠져나왔|이용하셨|사용하셨|구매하셨|처리됐|지불하셨|거래가 완료|이용 완료|차감완료|지불완료|이용하신|빠져나간|정상처리)"#)
            if !familiar {
                let contextual = matches(#"가맹점|매장명|이용처|거래처|인출됨|자동이체됨|정상처리됨|지갑에서|(?i:debit(?:ed)?|charged|paid|credited)"#)
                    || (matches(#"\d{1,2}:\d{2}"#) && matches(#"카드|체크|페이|은행|국내|해외"#))
                guard contextual, !notice.informationOnly else { return nil }
            } else if screeningOnly { return nil }
        } else if screeningOnly { return nil }
        let clean = text.replacingOccurrences(
            of: #"(?:이용\s*)?한도\s*잔여액"#, with: "한도", options: .regularExpression
        )
        .replacingOccurrences(of: noise, with: "", options: .regularExpression)
        .replacingOccurrences(
            of: #"(?:적립(?:금)?|할인액|포인트)\s*[:：]?\s*[\d,]+\s*원|[\d,]+\s*원\s*(?:적립|할인)"#, with: " ",
            options: .regularExpression)
        let hits = clean.matches(of: #/(?:\d{1,3}(?:,\d{3})+|\d+)\s*원|₩\s*[\d,]+/#).filter { match in
            guard match.range.lowerBound > clean.startIndex else { return true }
            let previous = clean[clean.index(before: match.range.lowerBound)]
            return !previous.isNumber && previous != "." && previous != ","
        }
        var amounts = [Int64]()
        for hit in hits {
            if let value = Int64(hit.0.filter(\.isNumber)), value > 0, value <= .limit,
                !amounts.contains(value)
            {
                amounts.append(value)
            }
        }
        let foreign = matches(#"(?i)USD|EUR|JPY|달러|\$|유로|엔화"#)
        guard !hits.isEmpty || foreign || matches(#"금액\s*비공개|금액\s*\*+"#) else { return nil }
        let amount = amounts.count == 1 ? amounts.first : nil
        let kind: Kind =
            refund
            ? .refund
            : internalMove ? .transfer : incoming ? .income : (payment || uncertain) ? .expense : .transfer
        let stripped = clean.replacingOccurrences(
            of: BankAccount.mask, with: " ", options: .regularExpression)
        let name = uncertain ? "" : merchant(in: stripped, source: notice.source)
        let transaction = transactionTime(in: clean, relativeTo: notice.time ?? now)
        let source = safe(String(NoticePreview.redact(notice.source).prefix(40)))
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
        row.proposal = Proposal(
            notice: NoticePreview(notice),
            amountChoices: (2...6).contains(amounts.count) && !foreign ? amounts : nil,
            warnings: uncertain ? ["수입·지출 확인"] : [])
        if !refund && !internalMove && (kind == .transfer || (incoming && !matches("급여|월급"))) {
            row.move = Movement(
                incoming: incoming, account: BankAccount.detect(original, source: source))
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
            #"차감됐어요|차감되었습니다|님이|썼어요|빠져나갔(?:어요|습니다)?|들어왔어요|사용했어요|지불했어요|이용했어요|보냈어요|받았어요"#,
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
                let candidate = safe(NoticePreview.redact(s))
                if !candidate.contains("•••") { return candidate }
            }
        }
        return ""
    }
}
