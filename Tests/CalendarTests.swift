import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

private func grid(_ book: Ledger, _ month: Date = noon, now: Date = noon, filter: Filter = Filter())
    -> LedgerCalendar
{
    LedgerCalendar(
        month: month, displayed: book.list(month, filter, now: now),
        includeExcluded: filter.excluded == true, now: now)
}

@Test func calendarUsesSeoulWeekdaysAndActualMonthLengths() {
    let feb = grid(Ledger(), day("2024-02-28T16:00:00"))
    #expect(feb.leadingBlanks == 4 && feb.days.count == 29)
    #expect(feb.days.last?.id == day("2024-02-29T00:00:00"))
    let sunday = grid(Ledger(), day("2026-02-01T00:00:00"))
    #expect(sunday.leadingBlanks == 0 && sunday.days.count == 28)
    let six = grid(Ledger(), day("2026-08-01T00:00:00"))
    #expect(six.leadingBlanks == 6 && six.days.count == 31)
}

@Test func dailyTotalsMatchHistoryAtMidnightAndOmitUnconfirmedAndFuture() {
    let start = day("2026-12-17T00:00:00")
    let expense = sample(.expense, 8200, date: start)
    let income = sample(.income, 60000, date: noon)
    var deleted = sample()
    deleted.deleted = true
    var proposed = sample()
    proposed.proposal = Proposal()
    var duplicate = sample()
    duplicate.review = .duplicate
    let book = Ledger(rows: [
        sample(.expense, 300, date: start - 1), expense, income, proposed, deleted, duplicate,
        sample(.expense, 500, date: noon + 1), sample(.income, 99, date: Seoul.month(noon) - 1),
    ])
    let cal = grid(book)
    #expect(cal.days[15].totals.spend == 300)
    #expect(cal.days[16].rows == [income, expense])
    #expect(cal.days[16].totals.net == 51800 && cal.days[16].isToday)
    #expect(cal.days[17].isFuture && cal.days[17].rows.isEmpty)
    #expect(cal.days.flatMap(\.rows).count == 3)
    #expect(cal.days.reduce(Int64(0)) { $0 + $1.totals.net } == cal.totals.net)
    #expect(cal.totals == Totals(book.list(noon, now: noon)))
}

@Test func calendarShowsTransfersWithoutCountingBothSides() {
    let group = UUID()
    var out = sample(.transfer)
    out.move = Movement(incoming: false, group: group)
    var other = sample(.transfer)
    other.move = Movement(incoming: true, group: group)
    let cal = grid(Ledger(rows: [out, other, sample(.settlement)]))
    #expect(cal.days[16].rows.count == 2)
    #expect(cal.days[16].totals == Totals([]))
    #expect(cal.days[15].rows.isEmpty)
}

@Test func calendarRefundReducesOnlyRefundDayAcrossYears() throws {
    let end = day("2026-12-31T23:59:59")
    let original = sample(.expense, 50000, date: end)
    var refund = sample(.refund, 7000, date: end + 1)
    refund.original = original.id
    var book = Ledger()
    try book.put(original)
    try book.put(refund)
    let dec = grid(book, end, now: end + 2)
    let jan = grid(book, end + 1, now: end + 2)
    #expect(dec.days[30].totals.spend == 50000)
    #expect(jan.days[0].totals.spend == -7000 && jan.days[0].totals.refunds == 7000)
    #expect(jan.totals.net == 7000 && jan.totals.income == 0)
}

@Test func calendarFiltersUseListExclusionSemantics() {
    var hidden = sample(.expense, 13000)
    hidden.excluded = true
    hidden.memo = "회사 식대"
    let book = Ledger(rows: [hidden, sample()])
    let all = grid(book)
    #expect(all.days[16].rows.count == 2 && all.totals.spend == 12500)
    let search = grid(book, filter: Filter(query: "식대"))
    #expect(search.days[16].rows == [hidden] && search.days[16].totals.spend == 0)
    let excluded = grid(book, filter: Filter(category: "식비", kind: .expense, excluded: true))
    #expect(excluded.days[16].totals.spend == 13000 && excluded.totals.spend == 13000)
    #expect(grid(book, filter: Filter(category: "교통")).days.allSatisfy { $0.rows.isEmpty })
}

@Test func calendarPicksLatestMatchButKeepsExplicitEmptyDay() {
    let cal = grid(Ledger(rows: [sample(date: noon - 86400)]))
    #expect(cal.selection(nil)?.number == 16)
    #expect(cal.selection(cal.days[3].id)?.number == 4)
    #expect(cal.selection(cal.days[23].id)?.number == 16)
    #expect(cal.selection(Seoul.offset(noon, -1))?.number == 16)
    #expect(grid(Ledger()).selection(nil)?.number == 17)
    #expect(grid(Ledger(), Seoul.offset(noon, -1)).selection(nil)?.number == 1)
}

@Test func calendarReflectsDateEditDeletionAndUndo() throws {
    var book = Ledger()
    try book.put(sample())
    var row = book.rows[0]
    row.date = noon - 86400
    _ = try book.edit(row)
    #expect(grid(book).days[16].rows.isEmpty && grid(book).days[15].totals.spend == 12500)
    row = book.rows[0]
    row.deleted = true
    let undo = try book.edit(row)
    #expect(grid(book).totals.spend == 0)
    try book.undo(undo)
    #expect(grid(book).days[15].totals.spend == 12500)
}

@Test func calendarCompactLabelsHandleUnitBoundaries() {
    #expect(LedgerCalendar.compact(12500) == "12,500")
    #expect(LedgerCalendar.compact(128500) == "12.9만")
    #expect(LedgerCalendar.compact(-3_500_000) == "−350만")
    #expect(LedgerCalendar.compact(99_999_999) == "1억")
    #expect(LedgerCalendar.compact(.limit) == "1조")
    #expect(!LedgerCalendar.compact(.min).isEmpty)
}
