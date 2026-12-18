import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif
private func entry(_ date: String, _ amount: Int64, _ kind: Kind = .expense) -> Entry {
    sample(kind, amount, date: day(date + "T10:00:00"))
}
private let base = [entry("2026-09-12", 80000), entry("2026-10-01", 100000), entry("2026-11-17", 120000)]
@Test func learnBeforeComparing() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let empty = b.pulse(noon, now: noon)
    #expect(empty.count == 0 && empty.delta == nil && empty.mood == .learning)
    _ = try b.confirm(b.questions)
    try b.put(base[1])
    let first = b.pulse(noon, now: noon)
    #expect(first.count == 1 && first.average == nil && first.samples.count == 1)
    try b.put(base[0])
    let second = b.pulse(noon, now: noon)
    #expect(second.average == 90000 && second.delta == -77500 && second.mood == .steady)
    #expect(second.balance.contains("수입 기록"))
}
@Test func equalPeriodAndFuture() {
    let rows =
        base + [
            entry("2026-12-01", 80000), entry("2026-12-01", 300000, .income), entry("2026-11-18", 70000),
            entry("2026-12-18", 120000), entry("2026-08-01", 39000),
        ]
    let b = Ledger(rows: rows)
    let p = b.pulse(noon, now: noon)
    #expect(p.average == 100000 && p.delta == -20000 && p.percent == -20 && p.mood == .saving)
    #expect(p.totals.net == 220000 && p.untilDay == 17)
    let finished = b.pulse(noon, now: day("2027-01-05T00:00:00"))
    #expect(finished.average == 123333 && finished.delta == 76667 && finished.untilDay == nil)
}
@Test func highSpendingEvenWithPositiveBalance() {
    let p = Ledger(rows: base + [entry("2026-12-02", 120000), entry("2026-12-10", 150000, .income)]).pulse(
        noon, now: noon)
    #expect(p.delta == 20000 && p.totals.net == 30000 && p.mood == .watching)
    #expect(p.percent == 20 && p.balance.contains("30,000원"))
}
@Test func lowerSpendingIsNotNecessarilySaving() {
    let p = Ledger(rows: base + [entry("2026-12-02", 80000), entry("2026-12-01", 50000, .income)]).pulse(
        noon, now: noon)
    #expect(p.delta == -20000 && p.totals.net == -30000 && p.mood == .watching)
    #expect(p.balance.contains("더 썼어요"))
}
@Test func comparableRefundsAndFilters() {
    var excluded = entry("2026-10-03", 90000)
    excluded.excluded = true
    let b = Ledger(
        rows: base + [
            excluded, entry("2026-12-02", 120000), entry("2026-12-03", 20000, .refund),
            entry("2026-12-04", 500000, .transfer),
        ])
    let p = b.pulse(noon, now: noon)
    #expect(p.totals.spend == 100000 && p.delta == 0 && p.mood == .steady)
    let q = b.pulse(noon, Filter(includeExcluded: true), now: noon)
    #expect(q.average == 130000 && q.filtered && q.mood == .steady)
}
@Test func noExpenseIsNotZeroSpend() {
    let p = Ledger(rows: base + [entry("2026-12-01", 150000, .income)]).pulse(noon, now: noon)
    #expect(p.delta == nil && p.mood == .learning)
    let b = Ledger(rows: base + [entry("2026-10-10", 300000, .refund), entry("2026-12-02", 80000)])
    let q = b.pulse(noon, now: noon)
    #expect(q.average == nil && q.percent == nil && q.mood == .learning)
}
@Test func shortMonthAndMissingMonth() {
    let now = day("2027-03-31T14:00:00")
    let raw = [
        entry("2026-12-31", 90000), entry("2027-01-30", 50000, .transfer), entry("2027-02-28", 110000),
        entry("2027-03-31", 100000),
    ]
    let p = Ledger(rows: raw).pulse(now, now: now)
    #expect(p.samples.map { $0.spend } == [110000, 90000])
    #expect(p.average == 100000 && p.basis.contains("기록한 2개월"))
    #expect(p.untilDay == 31 && p.mood == .steady)
}
@Test func refundAloneDoesNotSignalSavings() {
    let p = Ledger(rows: base + [entry("2026-12-01", 10000, .refund), entry("2026-12-01", 500000, .income)])
        .pulse(noon, now: noon)
    #expect(p.totals.spend == -10000 && p.mood == .learning && p.delta == nil)
}
