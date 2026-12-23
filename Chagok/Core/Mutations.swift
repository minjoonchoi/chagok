import Foundation

struct Reversal: Sendable {
    let before: [Entry]
    let after: [Entry]
    let ruleKey: String?
    let previousRule: String?
    var oldDirectory: Directory?
    var newDirectory: Directory?
    var corrections: [RuleChange] = []
}

extension Ledger {
    static func possibleDuplicate(_ row: Entry, _ prior: Entry) -> Bool {
        guard let amount = row.amount, !prior.deleted, prior.review != .duplicate, prior.id != row.id,
            prior.amount == amount, row.sameDirection(as: prior),
            abs(prior.date.timeIntervalSince(row.date)) <= 180
                || (prior.dayOnly && Seoul.calendar.isDate(prior.date, inSameDayAs: row.date))
        else { return false }
        if !row.paymentKey.isEmpty && prior.paymentKey == row.paymentKey { return true }
        // Two unlabelled shortcut calls may come from different apps. Flag them
        // for comparison; never use these weak signals as an idempotency key.
        return (prior.source != row.source || row.source == "단축어" || row.source.isEmpty) && !prior.dayOnly
            && (row.kind == .expense || row.move != nil || row.kind == .refund)
    }
    func duplicate(for row: Entry) -> Entry? {
        let candidates = rows.filter { Self.possibleDuplicate(row, $0) }
        return candidates.first { !$0.paymentKey.isEmpty && $0.paymentKey == row.paymentKey }
            ?? candidates.first { row.related(to: $0) }
            ?? candidates.min {
                abs($0.date.timeIntervalSince(row.date)) < abs($1.date.timeIntervalSince(row.date))
            }
    }
    func available(_ id: UUID, ignoring: UUID? = nil) -> Int64 {
        let used = rows.filter { $0.confirmed && $0.original == id && $0.id != ignoring }
            .reduce(Int64(0)) { $0 + $1.value }
        return (item(id)?.value ?? 0) - used
    }
    mutating func ingest(_ notice: Notice, now: Date = Date()) throws -> String {
        try ingestParsed(Parser.parse(notice, prefs: prefs, now: now), now: now)
    }
    mutating func ingestParsed(_ parsed: Entry?, now: Date) throws -> String {
        prefs.lastInput = now
        guard var row = parsed else {
            prefs.status = "거래 정보 없음"
            return prefs.status
        }
        if let key = row.eventKey, rows.contains(where: { $0.eventKey == key }) {
            prefs.status = "이미 기록한 거래"
            return prefs.status
        }
        personalize(&row)
        if let prior = duplicate(for: row) {
            row.review = .duplicate
            row.duplicateOf = prior.id
        } else {
            suggestRefund(&row)
        }
        if row.proposal == nil { row.proposal = Proposal() }
        try put(row)
        discover(row)
        try autoPair(row.id)
        prefs.status = "거래 제안 도착"
        return prefs.status
    }

    // Apply all changes to a value copy. The storage owner commits that copy only after success.
    mutating func put(_ input: Entry, remember: Bool = false, linking: Bool = false) throws {
        var row = input
        guard row.deleted || row.validParts else { throw LedgerError.parts }
        row.author = prefs.author
        if row.deleted { row.proposal = nil }
        row.merchant = Parser.safe(row.merchant)
        row.memo = Parser.safe(row.memo)
        row.method = Parser.safe(row.method)
        if let old = rows.first(where: { $0.id == row.id }) {
            guard linking || (!old.linked && !row.linked), old.revision == row.revision else {
                throw LedgerError.changed
            }
            if old.proposal != nil && row.proposal == nil && !linking && !row.deleted {
                throw LedgerError.changed
            }
            row.revision += 1
            row.author = old.author
        }
        if row.review == .ready && !row.deleted {
            guard row.value > 0 && row.value <= .limit else { throw LedgerError.amount }
        }
        if row.confirmed {
            if row.kind == .refund {
                guard let id = row.original, let base = item(id), base.confirmed, base.kind == .expense,
                    base.date <= row.date, base.id != row.id, available(id, ignoring: row.id) >= row.value
                else { throw LedgerError.refund }
                row.category = base.category
                row.merchant = base.merchant
                row.fixed = base.fixed
                row.excluded = base.excluded
            } else {
                row.original = nil
            }
        }
        let links = rows.indices.filter { rows[$0].confirmed && rows[$0].original == row.id }
        if !links.isEmpty {
            guard row.confirmed, row.kind == .expense,
                links.reduce(Int64(0), { $0 + rows[$1].value }) <= row.value,
                links.allSatisfy({ rows[$0].date >= row.date })
            else { throw LedgerError.linked }
            for i in links {
                rows[i].category = row.category
                rows[i].merchant = row.merchant
                rows[i].fixed = row.fixed
                rows[i].excluded = row.excluded
                rows[i].revision += 1
            }
        }
        if remember && !row.key.isEmpty { prefs.rules[row.key] = row.category }
        if let i = rows.firstIndex(where: { $0.id == row.id }) { rows[i] = row } else { rows.append(row) }
    }

    mutating func edit(_ row: Entry, remember: Bool = false) throws -> Reversal {
        let previous = self
        var row = row
        if let old = item(row.id) {
            if old.kind == .expense && row.kind != .expense { row.fixed = false }
            if old.key != row.key || old.amount != row.amount || old.kind != row.kind
                || Seoul.month(old.date) != Seoul.month(row.date) || row.fixed
            {
                row.recurringDeclined = nil
            } else if old.fixed && !row.fixed {
                row.recurringDeclined = true
            }
        }
        try put(row, remember: remember)
        let changes = rows.indices.filter { $0 >= previous.rows.count || previous.rows[$0] != rows[$0] }
        return Reversal(
            before: changes.compactMap { $0 < previous.rows.count ? previous.rows[$0] : nil },
            after: changes.map { rows[$0] },
            ruleKey: remember ? Parser.normalize(Parser.safe(row.merchant)) : nil,
            previousRule: previous.prefs.rules[Parser.normalize(Parser.safe(row.merchant))])
    }
    mutating func undo(_ action: Reversal) throws {
        guard action.corrections.allSatisfy({ prefs.corrections?[$0.key] == $0.after }) else {
            throw LedgerError.changed
        }
        for expected in action.after {
            guard let actual = rows.first(where: { $0.id == expected.id }),
                actual.revision == expected.revision
            else { throw LedgerError.changed }
        }
        if let old = action.oldDirectory, old != action.newDirectory {
            guard prefs.directory == action.newDirectory else { throw LedgerError.changed }
            prefs.directory = old
        }
        // Restore the parent first. Revalidate any new refunds recorded since the change.
        let values = action.after.sorted { $0.kind != .refund && $1.kind == .refund }
        for expected in values {
            guard let index = rows.firstIndex(where: { $0.id == expected.id }) else {
                throw LedgerError.changed
            }
            let old = action.before.first { $0.id == expected.id }
            var restored = old ?? expected
            restored.deleted = old?.deleted ?? true
            restored.revision = rows[index].revision
            try put(restored, linking: true)
        }
        for change in action.corrections {
            guard prefs.corrections?[change.key] == change.after else { throw LedgerError.changed }
            prefs.corrections?[change.key] = change.before
        }
        if let key = action.ruleKey, !key.isEmpty { prefs.rules[key] = action.previousRule }
    }
}
