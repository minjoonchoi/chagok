import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

func day(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + "+09:00")! }
let noon = day("2026-12-17T12:03:00")
func sample(_ kind: Kind = .expense, _ amount: Int64 = 12500, date: Date = noon) -> Entry {
    Entry(author: UUID(), date: date, kind: kind, amount: amount, merchant: "봄식당", category: "식비")
}
let card = Notice(title: "봄식당", body: "카드 승인 12,500원 누적 842,000원", source: "가상카드", time: noon)

@Test func cardAndPII() throws {
    var box = Ledger()
    _ = try box.ingest(card)
    let x = try #require(box.rows.first)
    #expect(x.amount == 12500 && x.merchant == "봄식당" && x.category == "식비")
    #expect(!x.confirmed && x.selectable && x.date == noon)
    var y = sample()
    y.memo = "1234-1234-1234-1234"
    try box.put(y)
    #expect(box.rows[1].memo == "•••")
    let text = String(decoding: try JSONEncoder().encode(box.rows), as: UTF8.self)
    #expect(!text.contains("842,000"))
}
@Test func parsingExamples() {
    let examples: [(String, String, Int64)] = [
        ("[가상카드] 1234 승인 12,500원 12/17 12:03 봄식당 누적 842,000원", "봄식당", 12500),
        ("스타벅스에서 6,500원을 결제했어요.\n남은 잔액 1,293,500원", "스타벅스", 6500),
        ("가을마트 11,500원 일시불 승인 한도 550,000원", "가을마트", 11500),
    ]
    for (body, name, amount) in examples {
        let x = Parser.parse(Notice(body: body), prefs: Preferences(), now: noon)
        #expect(x?.merchant == name)
        #expect(x?.amount == amount)
    }
}
@Test func ignoreNotices() throws {
    var box = Ledger()
    for message in ["승인거절 39,000원", "광고 결제 1원", "새 거래가 있습니다", "인증번호 123456", "결제 예정 10,000원", "결제 알림입니다"] {
        _ = try box.ingest(Notice(body: message))
    }
    #expect(box.rows.isEmpty)
}
@Test func uncertain() throws {
    var box = Ledger()
    _ = try box.ingest(Notice(title: "50,000원 송금 완료", body: "김민수에게 50,000원을 보냈습니다. 잔액 2,450,000원"))
    let x = try #require(box.inbox.first)
    #expect(x.amount == 50000 && x.merchant == "김민수" && x.review == .transfer)
    #expect(!x.confirmed && Totals(box.rows).spend == 0)
    _ = try box.ingest(Notice(body: "봄식당 승인 1,200원 9,000원"))
    #expect(box.inbox.last?.amount == nil)
}
@Test func duplicateAndUndo() throws {
    var ledger = Ledger()
    for source in ["카드", "토스", "문자"] {
        var input = card
        input.source = source
        _ = try ledger.ingest(input)
    }
    #expect(ledger.inbox.count == 3 && Totals(ledger.rows).spend == 0)
    _ = try ledger.confirm(ledger.questions.filter(\.selectable))
    #expect(ledger.inbox.count == 2 && Totals(ledger.rows).spend == 12500)
    var other = ledger.inbox[0]
    other.review = .ready
    other.duplicateOf = nil
    _ = try ledger.revise(other)
    let undo = try ledger.confirm(ledger.questions.filter(\.selectable))
    #expect(Totals(ledger.rows).spend == 25000)
    try ledger.undo(undo)
    #expect(Totals(ledger.rows).spend == 12500)
    var merge = ledger.inbox[0]
    merge.deleted = true
    let restore = try ledger.edit(merge)
    #expect(ledger.inbox.count == 1)
    try ledger.undo(restore)
    #expect(ledger.inbox.count == 2)
}
@Test func sameOrigin() throws {
    var ledger = Ledger()
    var a = card
    a.eventKey = "fakeID"
    _ = try ledger.ingest(a)
    _ = try ledger.ingest(a)
    #expect(ledger.rows.count == 1)
    var manual = Ledger()
    try manual.put(sample())
    _ = try manual.ingest(card)
    #expect(manual.inbox.count == 1)
}
@Test func totalsAndRefunds() throws {
    var b = Ledger()
    let original = sample()
    for entry in [sample(.income, 3_000_000), original, sample(.transfer, 500000)] { try b.put(entry) }
    _ = try b.ingest(Notice(title: "봄식당", body: "부분 취소 2,500원", time: noon))
    _ = try b.confirm(b.questions.filter(\.selectable))
    let t = Totals(b.rows)
    #expect(t.spend == 10000 && t.net == 2_990_000)
    #expect(b.rows.last?.original == original.id)
    var refund = sample(.refund, 10001)
    refund.original = original.id
    #expect(throws: LedgerError.refund) { try b.put(refund) }
    var removal = original
    removal.deleted = true
    #expect(throws: LedgerError.linked) { try b.put(removal) }
    var change = original
    change.category = "카페"
    let undo = try b.edit(change)
    #expect(b.rows.last?.category == "카페")
    try b.undo(undo)
    #expect(b.rows.last?.category == "식비")
}
@Test func boundary() throws {
    let d = day("2026-12-31T23:59:59")
    var b = Ledger()
    let purchase = sample(date: d)
    try b.put(purchase)
    var refund = sample(.refund, 2500, date: d + 1)
    refund.original = purchase.id
    try b.put(refund)
    #expect(Totals(b.list(d, now: d + 60)).spend == 12500)
    #expect(Totals(b.list(d + 1, now: d + 60)).spend == -2500)
    #expect(b.list(d, now: noon).isEmpty)
}
@Test func periodAndExclusion() throws {
    var b = Ledger()
    try b.put(sample())
    try b.put(sample(.expense, 900, date: day("2026-11-17T22:00:00")))
    try b.put(sample(.expense, 500, date: day("2026-11-18T00:00:00")))
    var e = sample()
    e.excluded = true
    try b.put(e)
    #expect(b.comparison(noon, Filter(), now: noon) == 11600)
    #expect(Totals(b.list(noon, now: noon)).spend == 12500)
    #expect(Totals(b.list(noon, now: noon), include: true).spend == 25000)
}

@Test func newYearNoticeAndUnknownAmount() throws {
    var book = Ledger()
    let input = Notice(body: "[가상카드] 1234 승인 12,500원 12/31 23:57 봄식당 누적 842,000원")
    _ = try book.ingest(input, now: day("2027-01-01T00:01:00"))
    #expect(book.rows.first?.date == day("2026-12-31T23:57:00"))
    #expect(book.rows.first?.estimated == false)
    _ = try book.ingest(Notice(body: "가상카드 USD 3.45 결제"))
    #expect(book.inbox.last?.review == .amount)
}
@Test func applyingAndReversingRule() throws {
    var book = Ledger()
    try book.put(sample())
    var edit = book.rows[0]
    edit.category = "육아·돌봄"
    let reversal = try book.edit(edit, remember: true)
    #expect(Parser.classify("봄 식당", book.prefs.rules) == "육아·돌봄")
    try book.undo(reversal)
    #expect(Parser.classify("봄 식당", book.prefs.rules) == "식비")
}
@Test func identitySurvivesDatabaseRoundTrip() throws {
    var book = Ledger()
    _ = try book.ingest(card)
    let original = book.rows[0]
    let data = try JSONEncoder().encode(original)
    #expect(try JSONDecoder().decode(Entry.self, from: data) == original)
    var invalid = original
    invalid.amount = 0
    #expect(throws: LedgerError.amount) { try book.put(invalid) }
    #expect(book.rows.first == original)
}
@Test func unknownMerchantAndInternalTransfer() throws {
    var ledger = Ledger()
    _ = try ledger.ingest(Notice(body: "카드 승인 20,000원"))
    _ = try ledger.ingest(Notice(body: "카드 대금 결제 330,000원"))
    _ = try ledger.ingest(Notice(body: "내 계좌로 100,000원 이체"))
    #expect(ledger.inbox.first?.review == .merchant)
    #expect(ledger.rows.filter { $0.kind == .transfer }.count == 2)
    #expect(Totals(ledger.rows).spend == 0)
}
@Test func linkedRefundFollowsFiltersAndProtectsPrincipal() throws {
    var book = Ledger()
    let original = sample()
    try book.put(original)
    var child = sample(.refund, 4000)
    child.original = original.id
    try book.put(child)
    var edit = original
    edit.amount = 3000
    #expect(throws: LedgerError.linked) { try book.put(edit) }
    edit.amount = 9000
    edit.excluded = true
    edit.fixed = true
    try book.put(edit)
    let filtered = book.list(noon, Filter(fixed: true, includeExcluded: true), now: noon, analysis: true)
    #expect(filtered.count == 2)
    #expect(Totals(filtered, include: true).spend == 5000)
    #expect(Totals(book.rows).net == 0)
}
