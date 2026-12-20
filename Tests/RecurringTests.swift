import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

private func charge(_ offset: Int, _ name: String = "달빛음악", amount: Int64 = 12900) -> Entry {
    var payment = sample(.expense, amount, date: Seoul.offset(noon, offset) + 3600)
    payment.merchant = name
    payment.category = "구독"
    return payment
}

@Test func consecutiveMonthsNotDaysOrChargeCount() throws {
    var january = charge(0, "달빛 음악")
    january.date = day("2026-01-31T23:50:00")
    var february = charge(0, "달빛-음악")
    february.date = day("2026-02-28T03:00:00")
    var december = charge(0)
    december.date = day("2025-12-22T14:00:00")
    var repeated = january
    repeated.id = UUID()
    repeated.date -= 86400
    #expect(RecurringPayments([january, repeated], now: noon).suggestions.isEmpty)
    let patterns = RecurringPayments([january, february, december, repeated], now: noon)
    let series = try #require(patterns.suggestions.first)
    #expect(series.months == 3 && series.targets.count == 4)
    #expect(series.payments.map(\.id) == [february, january, repeated, december].map(\.id))
}

@Test func interruptedMonthsAndMerchantAndPriceMustMatch() {
    let rows = [charge(0), charge(-2), charge(-1, "다른음악"), charge(-1, amount: 12901)]
    #expect(RecurringPayments(rows, now: noon).suggestions.isEmpty)
    let twoRuns = RecurringPayments([charge(0), charge(-1), charge(-3), charge(-4)], now: noon)
    #expect(twoRuns.suggestions.map(\.months) == [2, 2])
}

@Test func onlyConfirmedEligibleSpendingCanSupplyHistory() {
    let last = charge(-1)
    var cases: [Entry] = []
    for kind in [Kind.income, .refund, .transfer, .settlement] {
        var row = last
        row.kind = kind
        cases.append(row)
    }
    var deleted = last
    deleted.deleted = true
    var excluded = last
    excluded.excluded = true
    var duplicate = last
    duplicate.review = .duplicate
    var pending = last
    pending.proposal = Proposal()
    cases += [deleted, excluded, duplicate, pending, charge(1)]
    for entry in cases {
        #expect(RecurringPayments([entry, charge(0)], now: noon).suggestions.isEmpty)
    }
    #expect(RecurringPayments([charge(-1, ""), charge(0, " ")], now: noon).suggestions.isEmpty)
    #expect(RecurringPayments([charge(-1), charge(0)], now: Seoul.month(noon)).suggestions.isEmpty)
}

@Test func eligibleDraftSeesOnlyConfirmedEvidenceAndCanOptIn() throws {
    var ledger = Ledger()
    try ledger.put(charge(-1))
    _ = try ledger.receive(Notice(title: "달빛음악", body: "카드 승인 12,900원", source: "토스", time: noon), now: noon)
    let draft = try #require(ledger.inbox.first)
    let index = RecurringPayments(ledger.rows, now: noon)
    #expect(index.suggestions.isEmpty && index.consecutiveMonths(for: draft, now: noon) == 2)
    #expect(!draft.fixed)
    _ = try ledger.toggleRecurringDraft(draft, now: noon)
    #expect(ledger.list(noon, now: noon).isEmpty && SheetArchive(ledger).rows.count == 1)
    let undo = try ledger.swipe(.confirm, row: ledger.inbox[0], prior: nil)
    #expect(ledger.list(noon, Filter(fixed: true), now: noon).count == 1)
    #expect(!ledger.rows[0].fixed)
    try ledger.undo(undo)
    #expect(ledger.inbox.first?.fixed == true)
    _ = try ledger.pickKind(.settlement, for: ledger.inbox[0])
    #expect(!ledger.inbox[0].fixed)
}

@Test func ocrBackfillAndUncertainDrafts() throws {
    var ledger = Ledger()
    let batch = [Candidate(row: charge(-1), page: 1), Candidate(row: charge(0), page: 2)]
    _ = try ledger.proposeCaptures(batch)
    let older = ledger.rows[0]
    #expect(RecurringPayments(ledger.rows, now: noon).consecutiveMonths(for: older, now: noon) == nil)
    _ = try ledger.confirm([ledger.rows[1]])
    let index = RecurringPayments(ledger.rows, now: noon)
    #expect(index.consecutiveMonths(for: older, now: noon) == 2)
    var check = older
    check.review = .duplicate
    #expect(index.consecutiveMonths(for: check, now: noon) == nil)
    check.review = .ready
    check.proposal?.warnings = ["날짜 확인"]
    #expect(index.consecutiveMonths(for: check, now: noon) == nil)
}

@Test func groupedDecisionPreservesNetAndCanUndoPartialRefund() throws {
    let current = charge(0)
    var refund = sample(.refund, 2900)
    refund.original = current.id
    var ledger = Ledger()
    for row in [charge(-1), current, refund] { try ledger.put(row) }
    let series = try #require(RecurringPayments(ledger.rows, now: noon).suggestions.first)
    let change = try ledger.decideRecurring(series, accept: true, now: noon)
    #expect(ledger.rows.count == 3 && ledger.rows.allSatisfy(\.fixed))
    #expect(RecurringPayments(ledger.rows, now: noon).suggestions.isEmpty)
    #expect(Totals(ledger.list(noon, Filter(fixed: true), now: noon)).spend == 10000)
    #expect(ledger.list(noon, Filter(fixed: false), now: noon).isEmpty)
    let matrix = try SheetArchive(ledger).matrix()
    #expect(matrix.dropFirst().allSatisfy { $0[6] == .flag(true) })
    try ledger.undo(change)
    #expect(ledger.rows.allSatisfy { !$0.fixed })
    #expect(Totals(ledger.list(noon, now: noon)).spend == 10000)
}

@Test func fullRefundAndStaleDecisionsAreRejected() throws {
    let current = charge(0)
    var ledger = Ledger(rows: [charge(-1), current])
    let series = try #require(RecurringPayments(ledger.rows, now: noon).suggestions.first)
    var refund = sample(.refund, current.value)
    refund.original = current.id
    try ledger.put(refund)
    #expect(RecurringPayments(ledger.rows, now: noon).suggestions.isEmpty)
    #expect(throws: LedgerError.changed) { try ledger.decideRecurring(series, accept: true, now: noon) }
    #expect(ledger.rows.allSatisfy { !$0.fixed })
}

@Test func declinePersistsLocallyAndUndoRestoresChoice() throws {
    var fixed = charge(-1)
    fixed.fixed = true
    var ledger = Ledger(rows: [fixed, charge(0)])
    let group = try #require(RecurringPayments(ledger.rows, now: noon).suggestions.first)
    #expect(group.targets.count == 1)
    let undo = try ledger.decideRecurring(group, accept: false, now: noon)
    let saved = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode(ledger.rows))
    #expect(RecurringPayments(saved, now: noon).suggestions.isEmpty)
    #expect(saved[0] == fixed && !saved[1].fixed && saved[1].confirmed)
    try ledger.undo(undo)
    let restored = try #require(RecurringPayments(ledger.rows, now: noon).suggestions.first)
    _ = try ledger.decideRecurring(restored, accept: true, now: noon)
    var manuallyChanged = ledger.rows[1]
    manuallyChanged.fixed = false
    _ = try ledger.edit(manuallyChanged)
    #expect(RecurringPayments(ledger.rows, now: noon).suggestions.isEmpty)
    manuallyChanged = ledger.rows[1]
    manuallyChanged.amount = 15000
    _ = try ledger.edit(manuallyChanged)
    #expect(ledger.rows[1].recurringDeclined == nil)
}

@Test func recurringDebitIsOnlyAnOfferAndNeverOverridesAccountPairs() throws {
    var ledger = Ledger()
    try ledger.put(charge(-1))
    let debit = Notice(body: "달빛음악 자동이체 출금 12,900원", source: "토스", time: noon)
    _ = try ledger.receive(debit, now: noon)
    let pending = try #require(ledger.inbox.first)
    #expect(pending.review == .transfer && pending.merchant == "달빛음악")
    let index = RecurringPayments(ledger.rows, now: noon)
    #expect(ledger.recurringMonths(for: pending, index: index, now: noon) == 2)
    let undo = try ledger.toggleRecurringDraft(pending, now: noon)
    let choice = try #require(ledger.inbox.first)
    #expect(choice.fixed && choice.kind == .expense && !choice.confirmed)
    #expect(Totals(ledger.list(noon, now: noon)).spend == 0)
    try ledger.undo(undo)
    let restored = ledger.inbox[0]
    #expect(!restored.fixed && restored.review == .transfer)
    _ = try ledger.receive(Notice(body: "입금 12,900원", source: "다른은행", time: noon), now: noon)
    #expect(ledger.recurringMonths(for: restored, index: index, now: noon) == nil)
    #expect(throws: LedgerError.changed) { try ledger.toggleRecurringDraft(restored, now: noon) }
}

@Test func recurringDraftRechecksEvidenceAfterEdit() throws {
    var ledger = Ledger()
    try ledger.put(charge(-1))
    _ = try ledger.receive(Notice(body: "달빛음악 자동납부 12,900원", source: "거래 문자", time: noon), now: noon)
    let pending = try #require(ledger.inbox.first)
    #expect(pending.merchant == "달빛음악" && pending.kind == .expense)
    var original = ledger.rows[0]
    original.amount = 9990
    _ = try ledger.edit(original)
    #expect(throws: LedgerError.changed) { try ledger.toggleRecurringDraft(pending, now: noon) }
    #expect(ledger.inbox == [pending])
}
