import Foundation

// Coordinates are normalized from top left. OCR text lives only for this parsing call.
struct CaptureText: Sendable {
    var text: String
    var x: Double
    var y: Double
    var height: Double
    var confidence: Double = 1
    var width: Double = 0
}

enum CaptureProfile: String, CaseIterable, Identifiable, Sendable {
    case automatic = "자동 감지"
    case toss = "토스"
    case kakao = "카카오뱅크"
    case kb = "KB스타뱅킹"
    case shinhan = "신한 SOL뱅크"
    case hyundai = "현대카드"
    case samsung = "삼성카드"
    case pay = "KB Pay"
    case card = "기타 카드"
    case bank = "기타 계좌"
    var id: String { rawValue }
    var isCard: Bool { [.hyundai, .samsung, .pay, .card].contains(self) }
    func normalizedLine(_ input: String) -> String {
        var line = input
        let labels: [(String, String)]
        switch self {
        case .toss: labels = [("보냈어요", "송금"), ("받았어요", "입금"), ("썼어요", "결제"), ("캐시백", "입금")]
        case .kakao: labels = [("체크카드 승인", "결제"), ("이체출금", "송금"), ("이체입금", "입금"), ("ATM출금", "송금")]
        case .kb, .shinhan: labels = [("전자금융입금", "입금"), ("전자금융출금", "송금"), ("타행이체", "송금"), ("체크승인", "승인")]
        case .hyundai, .samsung, .pay, .card:
            labels = [("매출취소", "취소"), ("승인취소", "취소"), ("취소완료", "취소"), ("승인완료", "승인")]
        default: labels = []
        }
        for (from, to) in labels { line = line.replacingOccurrences(of: from, with: to) }
        return line
    }
    func resolved(_ title: String) -> Self {
        guard self == .automatic else { return self }
        let header = Parser.normalize(title)
        return Self.allCases.first { $0 != .automatic && header.contains(Parser.normalize($0.rawValue)) }
            ?? .automatic
    }
}

struct Candidate: Identifiable, Sendable {
    var row: Entry
    var imageY: Double?
    var nearby: [CaptureText] = []
    var modelLine: String?
    var choices: [Int64]?
    let page: Int
    var id: UUID { row.id }
    var warnings: [String] = []
    var selected = false
    var matchingIDs: [UUID] = []
    var duplicate: UUID? { matchingIDs.first }
    var approvedMatches = Set<UUID>()
    var valid: Bool { row.value > 0 && row.value <= .limit && !row.key.isEmpty && row.date <= Date() }
    var ready: Bool { valid && warnings.isEmpty && Set(matchingIDs) == approvedMatches }
    var reason: String {
        if Set(matchingIDs) != approvedMatches { return "중복 의심" }
        if let first = warnings.first { return first }
        if !valid { return "입력 확인" }
        if row.kind == .refund { return "처음 결제한 내역 확인" }
        if row.waiting { return "이체 확인" }
        return row.estimated ? "시각 미표기" : ""
    }
}

enum CaptureError: String, LocalizedError {
    case review = "거래 제안을 열어 빠진 내용이 있는지 확인해 주세요."
    case changed = "겹치는 거래가 있어요. 해당 제안에서 같은 거래인지 확인해 주세요."
    case unreadable = "이미지를 읽지 못했어요. 거래가 선명한 캡처를 선택해 주세요."
    case language = "이 기기에서는 한국어 문자 인식을 사용할 수 없어요."
    var errorDescription: String? { rawValue }
}

enum CaptureParser {
    private struct Line {
        var value: String
        var y: Double
        var h: Double
        var confidence: Double
    }
    private static func lines(_ tokens: [CaptureText]) -> [Line] {
        var bands = [[CaptureText]]()
        for item in tokens.sorted(by: { $0.y < $1.y }) {
            if let first = bands.last?.first,
                abs(first.y - item.y) <= max(0.001, min(first.height, item.height) * 0.65)
            {
                bands[bands.count - 1].append(item)
            } else {
                bands.append([item])
            }
        }
        return bands.map { band in
            let value = band.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ")
                .precomposedStringWithCanonicalMapping
                .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "－", with: "-")
                .replacingOccurrences(of: "＋", with: "+").replacingOccurrences(of: "，", with: ",")
            return Line(
                value: value, y: band[0].y, h: band[0].height, confidence: band.map(\.confidence).min() ?? 0)
        }
    }
    private static func remove(_ regex: String, _ text: String) -> String {
        text.replacingOccurrences(of: regex, with: " ", options: .regularExpression)
    }
    private static let datePattern =
        #"(?:(?:20\d{2})\s*[년./-]\s*)?\d{1,2}\s*[월./-]\s*\d{1,2}\s*(?:일|\.)?(?:\s*(?:\([월화수목금토일](?:요일)?\)|[월화수목금토일]요일))?"#
    private static let timePattern = #"(?:오전|오후)?\s*\d{1,2}:\d{2}(?::\d{2})?"#
    private static let balance =
        #"(?:거래\s*후\s*)?(?:잔액|잔고|누적|남은\s*돈|거래후금액|총금액|합계|총\s*지출|출금가능|사용가능|결제예정|한도|이용금액\s*합계|보유금액)\s*[:：]?\s*[+\-]?\s*[\d,]+\s*원?"#
    private static let header =
        #"^\s*(?:총\s*|합계|보유\s*잔액|이용금액|청구금액|이번\s*달|잔여한도|결제금액|보유자산|내\s*자산|계좌\s*잔액)\s*[:：]?\s*[\d,]+원|고객센터|인증번호|비밀번호|승인거절|승인\s*실패|결제\s*예정|총\s*\d+\s*건|이용한도|월\s*합계|예정금액|결제할\s*금액|조회기간|계좌번호|사용내역\s*합계|총\s*이용금액|이번\s*달\s*사용|광고"#
    private static func label(_ raw: String, profile: CaptureProfile) -> String {
        var v = remove(timePattern, remove(datePattern, raw))
        v = remove(#"^\s*\d{1,2}\s*일(?:\s*\([월화수목금토일]\))?|(?:\s*원)?\s*잔액\s*$|(?:입금|출금)\s*액"#, v)
        v = remove(
            #"자동\s*(?:이체|출금|납부|결제)|정기\s*결제|입금|출금|체크카드|신용카드|일시불|\d+개월|할부|승인|취소|환불|거래일시|이용내역|거래내역|이용대금|결제|보낸\s*돈|받은\s*돈|송금|이체|잔액|잔고|오늘|어제|내역조회|[|·:•]"#,
            v)
        v = remove(#"[\d*]{4,}|\S*\*+\S*"#, v)
        let stripped = v.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(
            in: .punctuationCharacters.union(.whitespaces))
        guard stripped.contains(where: \.isLetter), stripped.count <= 36, stripped != profile.rawValue,
            !["전체", "검색", "필터", "최신순", "상세", "원", "날짜", "금액", "잔액", "거래", "메모", "조회", "더보기"].contains(
                stripped)
        else { return "" }
        return Parser.safe(stripped)
    }
    private static func clock(_ s: String) -> (Int, Int)? {
        guard let t = s.firstMatch(of: #/(오전|오후)?\s*(\d{1,2}):(\d{2})/#), var h = Int(t.2), let m = Int(t.3),
            h < 24, m < 60
        else { return nil }
        if let ampm = t.1 { h = h % 12 + (ampm == "오후" ? 12 : 0) }
        return (h, m)
    }
    static func parse(
        _ tokens: [CaptureText], profile chosen: CaptureProfile, base: Date, page: Int, prefs: Preferences,
        now: Date = Date()
    ) -> [Candidate] {
        let items = lines(tokens)
        let profile = chosen.resolved(items.prefix(4).map(\.value).joined(separator: " "))
        let headerText = items.prefix(while: { !$0.value.contains("원") }).prefix(4).map(\.value).joined(
            separator: " ")
        let maskCount = items.filter {
            $0.value.range(of: BankAccount.mask, options: .regularExpression) != nil
        }.count
        let account = maskCount == 1 ? BankAccount.detect(headerText, source: profile.rawValue) : nil
        let calendar = Seoul.calendar
        var year = calendar.component(.year, from: base)
        var month = calendar.component(.month, from: base)
        var day: Int?
        var explicitYear = false
        var previous: Line?
        var weakDate = false
        var output = [Candidate]()
        for (index, line) in items.enumerated() {
            let s = profile.normalizedLine(line.value)
            if s.range(of: header, options: .regularExpression) != nil
                || (s.range(of: BankAccount.mask, options: .regularExpression) != nil && !s.contains("원"))
            {
                previous = nil
                continue
            }
            if let y = s.firstMatch(of: #/(20\d{2})\s*[년./-]\s*(\d{1,2})(?:월|[./-])/#), let yy = Int(y.1),
                let mm = Int(y.2)
            {
                year = yy
                month = mm
                explicitYear = true
                day = nil
            }
            if let d = s.firstMatch(
                of: #/(?:^|[^\d])(?:(?:20\d{2})\s*[년./-]\s*)?(\d{1,2})\s*[월./-]\s*(\d{1,2})(?:일|[^\d]|$)/#)
            {
                month = Int(d.1) ?? 0
                day = Int(d.2)
                previous = nil
                weakDate = line.confidence < 0.65
            } else if let d = s.firstMatch(of: #/^\s*(\d{1,2})일/#) {
                day = Int(d.1)
                previous = nil
                weakDate = line.confidence < 0.65
            } else if let m = s.firstMatch(of: #/^\s*(\d{1,2})월\s*$/#) {
                month = Int(m.1) ?? 0
                day = nil
                previous = nil
                continue
            }
            if s.contains("오늘") || s.contains("어제") {
                day = nil
                previous = nil
            }
            let noBalance = remove(#"\d[\d,]*\s*원\s*\(잔액\)"#, remove(balance, s))
            var editable = remove(timePattern, remove(datePattern, noBalance))
            let amounts = editable.matches(of: #/[+\-]?\s*(?:₩\s*)?(?:\d{1,3}(?:,\d{3})+|\d+)\s*원?/#).filter {
                hit in
                let value = hit.0
                if value.contains("-") && !value.contains("원") && !value.contains(",")
                    && s.contains(where: { $0 == "*" || $0 == "•" })
                {
                    return false
                }
                return value.contains("원") || value.contains("₩") || value.contains(",")
                    || value.contains("+") || value.contains("-")
            }
            guard let amount = amounts.first else {
                // A legible, dated card approval with no amount needs manual review.
                // Let the normal join win when a neighbouring amount may belong to this name.
                let title = label(editable, profile: profile)
                let nextHasPrice =
                    index + 1 < items.count && items[index + 1].y - line.y < 3.5 * line.h
                    && items[index + 1].value.range(
                        of: #"\d[\d,]*\s*원|₩|\d,\d{3}"#, options: .regularExpression) != nil
                if profile.isCard, let d = day, let t = clock(s), !nextHasPrice, !title.isEmpty,
                    title.allSatisfy({ $0.isLetter || $0 == " " }),
                    s.contains("승인") || s.contains("일시불"),
                    !["취소", "거절", "환불", "실패", "예정", "번호", "잔액", "인증", "비밀"].contains(where: s.contains)
                {
                    let fields = DateComponents(year: year, month: month, day: d, hour: t.0, minute: t.1)
                    if let date = calendar.date(from: fields), date <= now,
                        calendar.date(date, matchesComponents: fields)
                    {
                        let draft = Entry(
                            author: prefs.author, date: date, received: now, amount: nil,
                            merchant: title, category: Parser.classify(title, prefs.rules), method: "카드",
                            source: profile.rawValue + " 캡처", review: .amount)
                        var issues = ["금액 확인"]
                        if weakDate || (!explicitYear && month != calendar.component(.month, from: base)) {
                            issues.append("날짜 확인")
                        }
                        output.append(Candidate(row: draft, imageY: line.y, page: page, warnings: issues))
                        previous = nil
                        continue
                    }
                }
                if !title.isEmpty && !s.contains("잔액") && !s.contains("내역") {
                    previous = line
                } else {
                    previous = nil
                }
                continue
            }
            let money = String(amount.0)
            var combined = s
            var borrowed = false
            editable.replaceSubrange(amount.range, with: " ")
            var name = label(editable, profile: profile)
            var time = clock(s)
            var conf = line.confidence
            if name.isEmpty, let prior = previous, line.y - prior.y <= 2.3 * max(prior.h, line.h) {
                name = label(profile.normalizedLine(prior.value), profile: profile)
                combined = profile.normalizedLine(prior.value) + " " + s
                borrowed = true
                time = time ?? clock(prior.value)
                conf = min(conf, prior.confidence)
            }
            previous = nil
            if index + 1 < items.count {
                let next = items[index + 1]
                let meta = remove(balance, profile.normalizedLine(next.value))
                if next.y - line.y < line.h * 3.2 && !meta.contains("원") && !meta.contains(",")
                    && label(meta, profile: profile).isEmpty
                    && meta.range(of: datePattern, options: .regularExpression) == nil
                {
                    time = time ?? clock(meta)
                    combined += " " + meta
                }
            }
            if name.isEmpty && !money.contains("+") && !money.contains("-") && !s.contains("입금")
                && !s.contains("출금") && !s.contains("승인") && !s.contains("결제")
                && !(day != nil && money.contains("원") && !s.contains("잔액") && !s.contains("합계"))
            {
                continue
            }
            let amountValue = Int64(money.filter(\.isNumber))
            guard let n = amountValue, n > 0, n <= .limit else { continue }
            let components = DateComponents(
                year: year, month: month, day: day ?? 1, hour: time?.0 ?? 0, minute: time?.1 ?? 0)
            let candidateDate = calendar.date(from: components)
            let hasDate =
                day != nil && candidateDate.map { calendar.date($0, matchesComponents: components) } == true
            let date = hasDate ? (candidateDate ?? base) : calendar.startOfDay(for: base)
            var warnings = [String]()
            let kind: Kind
            if combined.contains("취소") || combined.contains("환불") {
                kind = .refund
            } else if combined.contains("이체") || combined.contains("송금") || combined.contains("카드대금")
                || combined.contains("보낸 돈")
            {
                kind = .transfer
                warnings.append("송금 용도 확인")
            } else if combined.contains("입금") || combined.contains("받은 돈") || money.contains("+") {
                kind = .income
            } else if profile.isCard || combined.contains("승인") || combined.contains("결제")
                || combined.contains("일시불") || combined.contains("출금") || combined.contains("자동납부")
                || money.contains("-")
            {
                kind = .expense
            } else {
                kind = .expense
                warnings.append("수입·지출 확인")
            }
            if borrowed || (profile.isCard && money.contains("+") && kind == .income)
                || (kind == .income && combined.contains("출금"))
                || (kind == .expense && combined.contains("입금"))
            {
                warnings.append("거래 구분 확인")
            }
            if combined.range(of: #"(?i)USD|EUR|JPY|달러|엔화|외화|\$"#, options: .regularExpression) != nil {
                warnings.append("원화 금액 확인")
            }
            if amounts.count > 1 { warnings.append("금액 후보 여러 개") }
            if !hasDate || weakDate || date > now
                || (!explicitYear && month != calendar.component(.month, from: base))
            {
                warnings.append("날짜 확인")
            }
            if name.isEmpty { warnings.append("사용처 확인") }
            if conf < 0.65 { warnings.append("인식 결과 확인") }
            var row = Entry(
                author: prefs.author, date: date > now ? calendar.startOfDay(for: base) : date, received: now,
                estimated: time == nil, kind: kind,
                amount: n, merchant: name, category: Parser.classify(name, prefs.rules),
                method: profile.isCard ? "카드" : "",
                source: profile == .automatic ? "캡처" : profile.rawValue + " 캡처")
            if !profile.isCard
                && !["카드대금", "급여", "월급", "캐시백", "결제", "승인", "환불", "취소"].contains(where: combined.contains),
                kind == .transfer || kind == .income || combined.contains("출금")
            {
                row.move = Movement(incoming: kind == .income, account: account)
                row.review = kind == .income ? .incoming : .transfer
            }
            var options: [Int64] = []
            if amounts.count > 1 && row.kind == .expense && row.move == nil && !warnings.contains("원화 금액 확인")
            {
                for match in amounts {
                    if let value = Int64(match.0.filter(\.isNumber)), value > 0 && value <= .limit,
                        !options.contains(value)
                    {
                        options.append(value)
                    }
                }
            }
            let choices = (2...6).contains(options.count) ? options : nil
            if choices != nil {
                row.amount = nil
                row.review = .amount
            }
            let modelLine = row.kind == .expense && row.move == nil ? NoticePreview.redact(combined) : nil
            // Only isolated, nearby name fragments may be used as visual evidence.
            var nearby = [CaptureText]()
            if name.isEmpty && modelLine != nil {
                for token in tokens where abs(token.y - line.y) <= min(0.06, 3.4 * line.h) {
                    let t = token.text
                    guard (2...28).contains(t.count), t.allSatisfy({ $0.isLetter || $0 == " " }),
                        t.range(of: header, options: .regularExpression) == nil,
                        !["잔액", "인증", "계좌", "번호", "고객", "안내", "이용", "은행", "비밀번호"].contains(where: t.contains),
                        label(t, profile: profile) == t,
                        !items.contains(where: {
                            abs($0.y - token.y) < abs(line.y - token.y) && $0.value.contains("원")
                        })
                    else { continue }
                    nearby.append(token)
                    if nearby.count == 4 { break }
                }
            }
            output.append(
                Candidate(
                    row: row, imageY: line.y, nearby: nearby, modelLine: modelLine, choices: choices,
                    page: page, warnings: warnings, selected: warnings.isEmpty))
        }
        return output
    }
}

extension Ledger {
    static func overlap(_ a: Entry, _ b: Entry) -> Bool {
        if a.move != nil && b.move != nil && !a.sameDirection(as: b) { return false }
        if a.move != nil && b.move != nil && !a.dayOnly && !b.dayOnly
            && abs(a.date.timeIntervalSince(b.date)) > 180
        {
            return false
        }
        guard !b.deleted, !a.key.isEmpty, a.amount == b.amount,
            a.paymentKey == b.paymentKey
                || (a.source != b.source && !a.dayOnly && !b.dayOnly && a.sameDirection(as: b)
                    && abs(a.date.timeIntervalSince(b.date)) <= 180),
            Seoul.calendar.isDate(a.date, inSameDayAs: b.date)
        else { return false }
        return a.sameDirection(as: b)
            || (a.kind != .refund && b.kind != .refund && (a.kind == .transfer || b.kind == .transfer))
    }
    func checked(_ batch: [Candidate]) -> [Candidate] {
        var seen = rows
        return batch.map { item in
            var copy = item
            copy.matchingIDs = seen.filter { Self.overlap(item.row, $0) }.map(\.id)
            if copy.matchingIDs.isEmpty { copy.approvedMatches = [] }
            if !copy.ready { copy.selected = false }
            seen.append(item.row)
            return copy
        }
    }
}
