import Foundation

// A pattern suggests a classification. It never creates a transaction or schedules a payment.
struct RecurringSeries: Identifiable, Equatable, Sendable {
    let payments: [Entry]  // Newest first, including already fixed expenses as evidence.
    let months: Int
    var id: UUID { payments[0].id }
    var targets: [Entry] { payments.filter { !$0.fixed } }
}

struct RecurringPayments: Sendable {
    private struct Key: Hashable, Sendable {
        let merchant: String
        let amount: Int64
        init?(_ row: Entry) {
            guard row.kind == .expense, !row.linked, !row.excluded, !row.deleted,
                row.recurringDeclined != true, row.value > 0, row.value <= .limit
            else { return nil }
            merchant = row.key
            guard !merchant.isEmpty else { return nil }
            amount = row.value
        }
    }

    private static func month(_ date: Date) -> Int {
        let parts = Seoul.calendar.dateComponents([.year, .month], from: date)
        return parts.year! * 12 + parts.month!
    }

    private var months: [Key: Set<Int>] = [:]
    private(set) var suggestions: [RecurringSeries] = []

    init(_ rows: [Entry] = [], now: Date = Date()) {
        var refunded: [UUID: Int64] = [:]
        for row in rows where row.confirmed && row.kind == .refund && row.date <= now {
            if let id = row.original { refunded[id, default: 0] += row.value }
        }
        var groups = [Key: [Int: [Entry]]]()
        for row in rows where row.confirmed && row.date <= now {
            guard let key = Key(row), refunded[row.id, default: 0] < row.value else { continue }
            groups[key, default: [:]][Self.month(row.date), default: []].append(row)
        }
        for (key, byMonth) in groups {
            months[key] = Set(byMonth.keys)
            for last in byMonth.keys where byMonth[last + 1] == nil && byMonth[last - 1] != nil {
                var index = last
                var payments: [Entry] = []
                while let values = byMonth[index] {
                    payments += values.sorted {
                        $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
                    }
                    index -= 1
                }
                if payments.contains(where: { !$0.fixed }) {
                    suggestions.append(RecurringSeries(payments: payments, months: last - index))
                }
            }
        }
        suggestions.sort {
            let regular = $0.payments.count == $0.months
            if regular != ($1.payments.count == $1.months) { return regular }
            let a = $0.payments[0]
            let b = $1.payments[0]
            return a.date == b.date ? a.id.uuidString < b.id.uuidString : a.date > b.date
        }
    }

    // A draft may ask about itself. It never establishes a pattern for another draft.
    func consecutiveMonths(for row: Entry, now: Date) -> Int? {
        guard row.selectable, !row.needsKindChoice, row.date <= now,
            let key = Key(row), let paid = months[key]
        else { return nil }
        let index = Self.month(row.date)
        var first = index
        var last = index
        while paid.contains(first - 1) { first -= 1 }
        while paid.contains(last + 1) { last += 1 }
        return first < last ? last - first + 1 : nil
    }
}

extension Ledger {
    // A bank debit with an unresolved purpose may offer a shortcut to expense.
    // Never pre-empt an account pair, a duplicate decision or an OCR warning.
    func recurringMonths(for row: Entry, index: RecurringPayments, now: Date) -> Int? {
        var expense = row
        if row.review == .transfer {
            guard row.waiting, row.move?.incoming == false, !row.linked,
                row.proposal?.pickedKind == nil, matches(row).isEmpty
            else { return nil }
            expense.kind = .expense
            expense.review = .ready
        }
        return index.consecutiveMonths(for: expense, now: now)
    }

    mutating func toggleRecurringDraft(_ snapshot: Entry, now: Date = Date()) throws -> Reversal {
        guard var row = item(snapshot.id), row.revision == snapshot.revision, !row.confirmed else {
            throw LedgerError.changed
        }
        if row.fixed {
            guard row.kind == .expense && row.selectable else { throw LedgerError.changed }
            row.fixed = false
        } else {
            guard recurringMonths(for: row, index: RecurringPayments(rows, now: now), now: now) != nil
            else { throw LedgerError.changed }
            row.kind = .expense
            row.review = .ready
            row.proposal?.pickedKind = .expense
            row.fixed = true
        }
        if let other = conflict(row) {
            row.review = .duplicate
            row.duplicateOf = other.id
        }
        return try edit(row)
    }

    // Recheck the exact group shown on screen, including revisions and full refunds.
    mutating func decideRecurring(_ series: RecurringSeries, accept: Bool, now: Date = Date()) throws
        -> Reversal
    {
        guard RecurringPayments(rows, now: now).suggestions.contains(series) else {
            throw LedgerError.changed
        }
        var next = self
        for var row in series.targets {
            if accept { row.fixed = true } else { row.recurringDeclined = true }
            try next.put(row)
        }
        let changed = rows.indices.filter { rows[$0] != next.rows[$0] }
        let before = changed.map { rows[$0] }
        self = next
        return Reversal(before: before, after: changed.map { rows[$0] }, ruleKey: nil, previousRule: nil)
    }
}
