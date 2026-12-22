import Foundation

enum Seoul {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        c.locale = Locale(identifier: "ko_KR")
        return c
    }()
    static func month(_ d: Date) -> Date { calendar.dateInterval(of: .month, for: d)!.start }
    static func offset(_ d: Date, _ n: Int) -> Date {
        calendar.date(byAdding: .month, value: n, to: month(d))!
    }
    static func text(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = calendar.locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }
    static func stamp(_ date: Date, now: Date = Date()) -> String {
        text(date, calendar.isDate(date, inSameDayAs: now) ? "'오늘' HH:mm" : "M월 d일 HH:mm")
    }
}

extension Int64 {
    static let limit: Int64 = 999_999_999_999
    var comma: String { formatted(.number.locale(Locale(identifier: "ko_KR"))) }
    var won: String { comma + "원" }
}

enum Kind: String, CaseIterable, Codable, Sendable {
    case expense = "지출"
    case income = "수입"
    case transfer = "이체"
    case settlement = "정산"
    case refund = "환불"
    var sign: String {
        switch self {
        case .expense: return "−"
        case .income, .refund: return "+"
        default: return ""
        }
    }
}
enum Review: String, Codable, Sendable {
    case ready, duplicate, transfer, amount, merchant, refund, incoming
}
let categories = ["식비", "카페", "장보기", "교통", "주거·통신", "육아·돌봄", "보험", "구독", "의료", "여가", "기타", "미분류"]

struct Entry: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var author: UUID
    var date: Date
    var received = Date()
    var estimated = false
    var kind: Kind = .expense
    var amount: Int64?
    var merchant = ""
    var category = "미분류"
    var method = ""
    var memo = ""
    var source = "직접 입력"
    var original: UUID?
    var duplicateOf: UUID?
    var distinctFrom: Set<UUID>?
    var eventKey: String?
    var fixed = false
    var recurringDeclined: Bool?
    var excluded = false
    var review: Review = .ready
    var revision = 1
    var deleted = false
    var move: Movement?
    var proposal: Proposal?
    var wasCorrected: Bool?
    var parts: [PurchasePart]?
    var confirmed: Bool { !deleted && review == .ready && proposal == nil }
    var display: String { merchant.isEmpty ? kind.rawValue : merchant }
    var value: Int64 { amount ?? 0 }
    var key: String { Parser.normalize(merchant) }
}

struct Preferences: Codable, Equatable, Sendable {
    private var storedDirectory: Directory?
    var directory: Directory {
        get { storedDirectory ?? Directory() }
        set { storedDirectory = newValue }
    }
    var author = UUID()
    var rules: [String: String] = [:]
    var corrections: [String: Correction]?
    var budgets: [String: Int64] = [:]
    var receipts: [String: ShortcutReceipt]?
    var lastInput: Date?
    var status = ""
}

enum LedgerError: String, Error, LocalizedError {
    case parts = "품목 이름과 금액을 확인해 주세요. 품목 합계는 결제액과 같아야 해요."
    case conflictingRules = "같은 사용처에 다른 규칙을 선택했어요. 한 건씩 확인해 주세요."
    case amount = "1원부터 999,999,999,999원까지 입력해 주세요."
    case linked = "연결된 환불을 먼저 수정해 주세요."
    case refund = "처음 결제한 날짜와 아직 환불받을 수 있는 금액을 확인해 주세요."
    case changed = "거래가 변경됐어요. 다시 열어 확인해 주세요."
    case storage = "저장한 내역을 열지 못했어요. iPhone 잠금을 풀고 다시 시도해 주세요."
    var errorDescription: String? { rawValue }
}

struct Filter: Equatable, Hashable, Sendable {
    var query = ""
    var category: String?
    var kind: Kind?
    var excluded: Bool?
    var fixed: Bool?
    var includeExcluded = false
    var merchant: String?
    var brand: String?
    var spendingOnly = false
    var weekendOnly = false
    var minimum: Int64?
    var maximum: Int64?
    var deliveryOnly = false
    var omitMealAllowance = false
    var active: Bool { self != Filter() }
    func accepts(_ row: Entry) -> Bool {
        if weekendOnly && ![1, 7].contains(Seoul.calendar.component(.weekday, from: row.date)) {
            return false
        }
        if let minimum, row.value < minimum { return false }
        if let maximum, row.value > maximum { return false }
        if deliveryOnly && !row.isDelivery { return false }
        if omitMealAllowance && (row.key.contains("식대") || row.memo.contains("식대")) { return false }
        if let category, row.category != category { return false }
        if let kind, row.kind != kind { return false }
        if let fixed, row.fixed != fixed { return false }
        if let excluded, row.excluded != excluded { return false }
        if let brand, row.brand != brand { return false }
        if let merchant, row.merchant != merchant { return false }
        if spendingOnly && row.kind != .expense && row.kind != .refund { return false }
        return query.isEmpty
            || [row.merchant, row.memo].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
struct Totals: Equatable {
    var income: Int64 = 0
    var spend: Int64 = 0
    var refunds: Int64 = 0
    var net: Int64 { income - spend }
    init(_ rows: [Entry], include: Bool = false) {
        for row in rows where row.confirmed && (include || !row.excluded) {
            switch row.kind {
            case .expense: spend += row.value
            case .income: income += row.value
            case .refund:
                spend -= row.value
                refunds += row.value
            default: break
            }
        }
    }
}

struct Ledger: Equatable, Sendable {
    var rows: [Entry] = []
    var prefs = Preferences()
    var inbox: [Entry] { rows.filter { !$0.deleted && !$0.confirmed } }
    func item(_ id: UUID?) -> Entry? { rows.first { $0.id == id && !$0.deleted } }
    func list(_ month: Date, _ filter: Filter = Filter(), now: Date = Date(), analysis: Bool = false)
        -> [Entry]
    {
        let start = Seoul.month(month)
        let end = Seoul.offset(start, 1)
        let source = filter.category == nil ? rows : byCategory(rows)
        return source.filter {
            !$0.shadow && $0.confirmed && $0.date >= start && $0.date < end && $0.date <= now
                && (!analysis || filter.includeExcluded || !$0.excluded) && filter.accepts($0)
        }.sorted { $0.date == $1.date ? $0.received > $1.received : $0.date > $1.date }
    }
    func comparison(_ month: Date, _ filter: Filter, now: Date = Date()) -> Int64? {
        let current = list(month, filter, now: now, analysis: true)
        var previous = list(Seoul.offset(month, -1), filter, now: now, analysis: true)
        if Seoul.month(now) == Seoul.month(month) {
            let day = Seoul.calendar.component(.day, from: now)
            previous = previous.filter { Seoul.calendar.component(.day, from: $0.date) <= day }
        }
        let usable: (Entry) -> Bool = { $0.kind == .expense || $0.kind == .refund }
        guard current.contains(where: usable), previous.contains(where: usable) else { return nil }
        return Totals(current, include: true).spend - Totals(previous, include: true).spend
    }
}
