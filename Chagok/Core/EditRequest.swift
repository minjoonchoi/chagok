import Foundation

enum RequestError: String, LocalizedError {
    case unclear = "사용처와 바꿀 내용을 알려 주세요. 예를 들어 ‘이번 달 티머니를 변동비로 변경’처럼요."
    case empty = "조건에 맞는 거래가 없어요. 기간과 사용처를 확인해 주세요."
    case limit = "한 번에 300건까지 바꿀 수 있어요. 기간이나 조건을 좁혀 주세요."
    var errorDescription: String? { rawValue }
}
enum EditAction: Sendable, Equatable {
    case exclude(Bool)
    case fixed(Bool)
    case category(String)
    case subscription
    var label: String {
        switch self {
        case .exclude(let value): return value ? "합계에서 빼기" : "합계에 넣기"
        case .fixed(let value): return value ? "고정비" : "변동비"
        case .subscription: return "구독 · 고정비"
        case .category(let value): return value
        }
    }
    func apply(_ row: inout Entry) {
        switch self {
        case .exclude(let value): row.excluded = value
        case .fixed(let value): row.fixed = value
        case .subscription:
            row.category = "구독"
            row.fixed = true
        case .category(let value): row.category = value
        }
    }
}

struct EditRequest: Identifiable, Sendable {
    let id = UUID()
    let month: Date?
    let action: EditAction
    let labels: [String]
    let targets: [Entry]
    let affected: [Entry]
    let before: Totals
    let after: Totals
    let skipped: Int

    static func isCommand(_ raw: String) -> Bool {
        let s = Parser.normalize(raw)
        return [
            "변경", "바꿔", "수정", "분류해", "지정해", "제외해", "포함해", "제외시켜", "처리해", "통계제외", "통계에서제외", "통계포함", "통계에포함", "합계에서빼", "합계에넣어",
        ].contains(where: s.contains)
    }

    // A command can only operate on names actually present in both the text and the ledger.
    init(_ raw: String, book: Ledger, selected: Date, now: Date, hint: TextChoice? = nil) throws {
        guard Self.isCommand(raw), KoreanInput.safe(raw),
            !["삭제", "말고", "말아", "빼고", "취소", "않", "안해", "제외하고"].contains(where: Parser.normalize(raw).contains)
        else { throw RequestError.unclear }
        var s = Parser.normalize(raw)
            .replacingOccurrences(of: "합계에서빼", with: "통계에서제외")
            .replacingOccurrences(of: "합계에넣어", with: "통계에포함")
        var changes = [EditAction]()
        if s.contains("제외") { changes.append(.exclude(true)) }
        if s.contains("포함") { changes.append(.exclude(false)) }
        if s.contains("구독고정비") {
            changes.append(.subscription)
        } else if s.contains("고정비") {
            changes.append(.fixed(true))
        }
        if s.contains("변동비") { changes.append(.fixed(false)) }
        let targetCategories = categories.filter {
            s.contains(Parser.normalize($0) + "로") || s.contains(Parser.normalize($0) + "으로")
        }
        for category in targetCategories { changes.append(.category(category)) }
        if changes.isEmpty, let choice = hint?.verified(in: raw), choice.category != "미분류", s.contains("분류해"),
            s.contains(Parser.normalize(choice.category))
        {
            changes.append(.category(choice.category))
        }
        guard changes.count == 1, let action = changes.first else { throw RequestError.unclear }
        self.action = action
        let calendar = Seoul.calendar
        var period: Date? = Seoul.month(selected)
        guard ["이번달", "저번달", "지난달", "전체기간", "모든달", "매월"].filter({ s.contains($0) }).count <= 1 else {
            throw RequestError.unclear
        }
        if s.contains("이번달") { period = Seoul.month(now) }
        if s.contains("저번달") || s.contains("지난달") { period = Seoul.offset(now, -1) }
        if s.contains("전체기간") || s.contains("모든달") || s.contains("매월") { period = nil }
        self.month = period
        var description = [period.map { Seoul.text($0, "yyyy년 M월") } ?? "전체 기간"]
        var day: Int?
        if let d = s.firstMatch(of: #/(\d{1,2})일/#), let n = Int(d.1), (1...31).contains(n) {
            day = n
            description.append("\(n)일")
            s.removeSubrange(d.range)
        }
        let weekend = s.contains("주말")
        let weekday = s.contains("평일")
        let lunch = s.contains("점심")
        guard !(weekday && weekend) else { throw RequestError.unclear }
        if weekend || weekday { description.append(weekend ? "주말" : "평일") }
        if lunch { description.append("11시~14시 전 · 시각 확인된 건") }
        var low: Int64?
        var high: Int64?
        if let m = s.firstMatch(of: #/(\d+(?:만|천)?원)(이하|미만|이상|초과)/#) {
            guard let (value, _) = KoreanInput.money(String(m.1)),
                raw.range(of: #"[0-9]\s*\.\s*[0-9]"#, options: .regularExpression) == nil
            else { throw RequestError.unclear }
            switch String(m.2) {
            case "이하": high = value
            case "미만": high = value - 1
            case "이상": low = value
            default: low = value + 1
            }
            description.append(value.won + " " + String(m.2))
            s.removeSubrange(m.range)
        }
        let incoming = s.contains("입금") || s.contains("수입")
        if incoming && (s.contains("지출") || s.contains("결제")) { throw RequestError.unclear }
        if incoming && action == .subscription { throw RequestError.unclear }
        if incoming, case .fixed = action { throw RequestError.unclear }
        description.append(incoming ? "수입" : "지출")
        let source = book.rows.filter { row in
            row.confirmed && !row.linked && row.date <= now && row.kind == (incoming ? .income : .expense)
                && (period == nil || Seoul.month(row.date) == period) && !row.key.isEmpty
        }
        let words = Set(source.flatMap { [$0.merchant, $0.brand] }).filter { Parser.normalize($0).count >= 2 }
        var keys = Set<String>()
        for name in words.sorted(by: { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }) {
            let key = Parser.normalize(name)
            guard s.contains(key),
                !["결제", "식대", "통계", "카드", "입금", "수입", "이번달", "고정비", "변동비", "거래", "지출"].contains(key)
            else { continue }
            keys.insert(key)
            description.append(name)
            s = s.replacingOccurrences(of: key, with: "")
        }
        guard !keys.isEmpty else { throw RequestError.unclear }
        let allowance = s.contains("식대")
        if allowance { description.append("식대 표시") }
        if action == .subscription { s = s.replacingOccurrences(of: "구독고정비", with: "") }
        if case .category(let value) = action {
            s = s.replacingOccurrences(of: Parser.normalize(value), with: "")
        }
        for word in [
            "이번달", "지난달", "저번달", "전체기간", "모든달", "매월", "평일", "주말", "점심", "통계에서", "통계에", "통계", "제외시켜", "제외",
            "포함", "고정비", "변동비", "식대", "들어오는", "사용한", "사용분", "결제", "지출", "거래", "내역", "입금", "수입", "전부", "모두",
            "전체", "분류해", "처리해", "지정해", "변경", "바꿔", "수정", "주세요", "해줘", "해", "줘", "으로", "로", "그리고", "하고", "와",
            "과", "에", "을", "를", "은", "는", "만", "도", "중", "의", "다",
        ] {
            s = s.replacingOccurrences(of: word, with: "")
        }
        guard s.isEmpty else { throw RequestError.unclear }
        var proposed = [Entry]()
        var skip = 0
        for row in source {
            guard keys.contains(row.key) || keys.contains(Parser.normalize(row.brand)),
                !allowance || row.memo.contains("식대") || row.merchant.contains("식대"),
                day == nil || calendar.component(.day, from: row.date) == day,
                !weekday || !calendar.isDateInWeekend(row.date),
                !weekend || calendar.isDateInWeekend(row.date),
                row.value >= (low ?? 1), row.value <= (high ?? .limit)
            else { continue }
            if lunch && row.estimated {
                skip += 1
                continue
            }
            if lunch && !(11...13).contains(calendar.component(.hour, from: row.date)) { continue }
            if action == .subscription, row.parts != nil {
                skip += 1
                continue
            }
            if case .category = action, row.parts != nil {
                skip += 1
                continue
            }
            var changed = row
            action.apply(&changed)
            if changed != row { proposed.append(row) }
        }
        guard !proposed.isEmpty else { throw RequestError.empty }
        guard proposed.count <= 300 else { throw RequestError.limit }
        targets = proposed
        labels = description
        skipped = skip
        let ids = Set(proposed.map(\.id))
        let all = book.rows.filter { row in
            row.confirmed && (ids.contains(row.id) || row.original.map(ids.contains) == true)
        }
        affected = all
        before = Totals(all)
        after = Totals(
            all.map {
                var row = $0
                action.apply(&row)
                return row
            })
    }
}

extension Ledger {
    mutating func performEdit(_ request: EditRequest) throws -> Reversal {
        let ids = Set(request.targets.map(\.id))
        let current = rows.filter { row in
            row.confirmed && (ids.contains(row.id) || row.original.map(ids.contains) == true)
        }
        guard Set(current.map(\.id)) == Set(request.affected.map(\.id)),
            request.affected.allSatisfy({ item($0.id) == $0 })
        else { throw LedgerError.changed }
        var next = self
        for var row in request.targets {
            request.action.apply(&row)
            _ = try next.edit(row)
        }
        let result = Reversal(
            before: current, after: current.compactMap { next.item($0.id) }, ruleKey: nil, previousRule: nil)
        self = next
        return result
    }
}
