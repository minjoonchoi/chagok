import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

private func named(_ name: String, _ amount: Int64 = 12500, _ date: Date = noon) -> Entry {
    var row = sample(.expense, amount, date: date)
    row.merchant = name
    return row
}

@Test func previewScopeAndUndo() throws {
    var book = Ledger()
    let base = named("배달의민족")
    var ref = sample(.refund, 2500)
    ref.original = base.id
    var missed = named("배달의민족")
    missed.estimated = true
    for row in [
        base, ref, missed, named("배달의민족", 21000), named("배달의민족", 12500, day("2026-12-13T12:03:00")),
        named("배달의민족", 12000, day("2026-12-16T14:00:00")), sample(),
    ] { try book.put(row) }
    let plan = try EditRequest(
        "이번 달 배달의민족 결제 중 평일 점심에 사용한 2만 원 이하의 거래를 통계에서 제외해줘.", book: book, selected: noon, now: noon)
    #expect(plan.before.spend == 10000 && plan.after.spend == 0 && plan.skipped == 1)
    #expect(plan.targets.map(\.id) == [base.id])
    let undo = try book.performEdit(plan)
    #expect(book.rows.filter(\.excluded).count == 2)
    try book.undo(undo)
    #expect(book.rows.filter { $0.excluded }.isEmpty)
    #expect(throws: LedgerError.changed) { try book.performEdit(plan) }
}

@Test func explicitCombinedCommand() throws {
    var book = Ledger(rows: [named("넷플릭스"), named("디즈니플러스"), sample()])
    let plan = try EditRequest("넷플릭스와 디즈니플러스는 구독 고정비로 변경해줘", book: book, selected: noon, now: noon)
    _ = try book.performEdit(plan)
    #expect(book.rows.filter { $0.category == "구독" && $0.fixed }.count == 2)
    #expect(!book.rows[2].fixed)
}
@Test func allowanceNeedsEvidence() throws {
    var actual = named("두나무", 150000, day("2026-11-22T11:10:00"))
    actual.kind = .income
    var salary = actual
    salary.id = UUID()
    actual.memo = "식대"
    let book = Ledger(rows: [actual, salary])
    let plan = try EditRequest("매월 22일에 들어오는 두나무 식대 입금도 제외해줘", book: book, selected: noon, now: noon)
    #expect(plan.targets == [actual])
    #expect(plan.after.income == 0)
}
@Test func rejectAmbiguousCommands() throws {
    var item = named("티머니")
    item.fixed = true
    let book = Ledger(rows: [item])
    let plan = try EditRequest("티머니는 전부 변동비로 바꿔줘", book: book, selected: noon, now: noon)
    #expect(plan.action == .fixed(false))
    for request in [
        "티머니 빼고 변동비로 변경", "티머니 삭제해줘", "티머니를 고정비 변동비로 변경", "변동비로 변경", "티머니 새벽 거래 변동비로 변경",
        "티머니 2.5만원 이하 통계에서 제외해줘",
    ] {
        #expect(throws: RequestError.self) { try EditRequest(request, book: book, selected: noon, now: noon) }
    }
}
@Test func confirmedCorrectionNeedsConsent() throws {
    var book = Ledger()
    for offset in [-2, -1, 0] {
        var n = card
        n.time = noon.addingTimeInterval(Double(offset) * 86400)
        _ = try book.ingest(n, now: n.time!)
        var row = try #require(book.inbox.first)
        if offset < 0 {
            #expect(book.pattern(for: row) == nil)
            row.category = "카페"
            _ = try book.revise(row)
            _ = try book.confirm(book.inbox)
        } else {
            let suggestion = try #require(book.pattern(for: row))
            let undo = try book.usePattern(suggestion, for: row)
            #expect(book.inbox.first?.category == "카페" && book.prefs.corrections?.isEmpty != false)
            try book.undo(undo)
            #expect(book.inbox.first?.category == "식비")
        }
    }
}

@Test func multiNoticeAgreementAndUndo() throws {
    var book = Ledger()
    for source in ["가상카드", "토스", "거래 문자"] {
        var n = card
        n.source = source
        _ = try book.ingest(n, now: noon)
    }
    let first = try #require(book.rows.last)
    let bundle = try #require(NoticeBundle(first, visible: book.inbox))
    #expect(bundle.all.count == 3 && bundle.namesMatch)
    let undo = try book.confirmBundle(bundle)
    #expect(book.inbox.isEmpty && Totals(book.rows).spend == 12500)
    #expect(book.rows.allSatisfy { $0.proposal == nil })
    try book.undo(undo)
    #expect(book.inbox.count == 3 && Totals(book.rows).spend == 0)
    #expect(throws: LedgerError.changed) { try book.confirmBundle(bundle) }
}
@Test func sameSourceNeverBundles() throws {
    var book = Ledger()
    _ = try book.ingest(card)
    _ = try book.ingest(card)
    #expect(NoticeBundle(book.rows[1], visible: book.inbox) == nil)
}
@Test func transferSettlementEvidence() {
    var x = sample(.expense, 25000)
    x.memo = "김민수 점심"
    var y = named("김민수")
    y.kind = .income
    y.move = Movement(incoming: true)
    y.review = .incoming
    #expect(Ledger(rows: [x, y]).settlementEvidence(y) == x)
    var z = x
    z.id = UUID()
    #expect(Ledger(rows: [x, y, z]).settlementEvidence(y) == nil)
}

@Test func receiptReconcilesAndRefundsAcrossMonths() throws {
    var book = Ledger()
    var shop = sample()
    shop.parts = PurchasePart.read(
        ["우유 2,500 1 2,500", "기저귀 10,000원", "총 합계 12,500", "카드 123456789 12,500", "할인 200"].enumerated().map {
            CaptureText(text: $0.element, x: 0, y: Double($0.offset) / 8, height: 0.04)
        })
    #expect(shop.parts?.count == 2 && shop.validParts)
    try book.put(shop)
    let jan = day("2027-01-01T00:03:00")
    var refund = sample(.refund, 11000, date: jan)
    refund.original = shop.id
    try book.put(refund)
    let list = book.byCategory(book.rows)
    #expect(Totals(list).spend == 1500 && Totals(book.rows) == Totals(list))
    var filter = Filter()
    filter.category = "육아·돌봄"
    #expect(Totals(book.list(noon, filter, now: jan)).spend == 10000)
    #expect(Totals(book.list(jan, filter, now: jan)).spend == -10000)
    #expect(book.item(shop.id)?.value == 12500)
    let copy = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(shop))
    #expect(copy == shop)
}
@Test func invalidReceiptNeverCommits() {
    var book = Ledger()
    var row = sample()
    row.parts = [PurchasePart(name: "과일", category: "장보기", amount: 500)]
    #expect(throws: LedgerError.parts) { try book.put(row) }
    row.parts = [PurchasePart(name: "1234567890", category: "기타", amount: 12500)]
    #expect(throws: LedgerError.parts) { try book.put(row) }
    #expect(book.rows.isEmpty)
}
@Test func statementStrictMatching() throws {
    var book = Ledger(rows: [sample()])
    let csv =
        "이용일,가맹점명,이용금액,승인구분\r\n2026-12-17 12:03,봄식당,\"12,500\",승인\r\n2026.12.17,봄식당,11000,결제\r\n20261217,겨울카페,-6000,승인취소\r\n2026-02-30,봄식당,777,승인\r\n2026-12-17,가상카드1234567890,123,승인\r\n2026-12-17,겨울카페,200,거절"
    let input = try Statement.csv(Data(csv.utf8), prefs: book.prefs)
    let review = StatementReview(input, book: book)
    #expect(review.skipped == 3 && review.matched.count == 1 && review.pending.count == 2)
    #expect(review.pending.first?.warnings.isEmpty == false && review.pending.last?.row.kind == .refund)
    _ = try book.proposeCaptures(review.pending)
    #expect(book.inbox.count == 2 && Totals(book.rows).spend == 12500)
}
@Test func sameDayWithoutTimeNeedsReview() throws {
    let data = Data("이용일\t가맹점명\t이용금액(원)\n2026/12/17\t봄식당\t12500".utf8)
    let input = try Statement.csv(data, prefs: Preferences())
    let result = StatementReview(input, book: Ledger(rows: [sample()]))
    #expect(result.matched.isEmpty && result.pending.first?.row.dayOnly == true)
    #expect(throws: StatementIssue.invalid) {
        try Statement.csv(Data("카드번호,비밀번호".utf8), prefs: Preferences())
    }
}
@Test func statementMultipleMatchesAreNotRemoved() {
    let duplicate = Statement(rows: [Candidate(row: sample(), page: 1), Candidate(row: sample(), page: 2)])
    let review = StatementReview(duplicate, book: Ledger(rows: [sample()]))
    #expect(review.pending.count == 2 && review.matched.isEmpty)
}
@Test func budgetAndSimulation() throws {
    var previous = named("넷플릭스", 10000, day("2026-11-10T09:00:00"))
    previous.fixed = true
    var older = previous
    older.id = UUID()
    older.date = day("2026-10-10T09:00:00")
    var book = Ledger(rows: [older, previous])
    let before = MonthlyReview(book, month: noon, filter: Filter(), now: noon)
    #expect(before.typical == 10000 && before.pace == nil && before.project(daily: 10000) == nil)
    for i in 1...3 {
        try book.put(sample(.expense, 17000, date: noon.addingTimeInterval(Double(-i) * 86400)))
    }
    let report = MonthlyReview(book, month: noon, filter: Filter(), now: noon)
    #expect(report.pace == 3000 && report.pending == 10000)
    #expect(report.project(daily: 1000) == 75000 && report.remainingDays == 14)
    var current = named("NETFLIX", 12000)
    current.proposal = Proposal()
    #expect(book.reviewNote(current)?.contains("24,000원") == true)
    #expect(current.merchant == "NETFLIX")
    current.proposal = nil
    current.fixed = true
    current.merchant = "넷플릭스"
    try book.put(current)
    #expect(MonthlyReview(book, month: noon, filter: Filter(), now: noon).pending == 0)
}
@Test func unusualChargeAndUnknownLanguage() throws {
    let book = Ledger(
        rows: (1...4).map { sample(.expense, 10000, date: noon.addingTimeInterval(Double(-$0) * 86400)) })
    var draft = sample(.expense, 50000)
    draft.proposal = Proposal()
    #expect(book.reviewNote(draft) != nil)
    let x = try #require(Parser.parse(Notice(body: "봄상점 이용하셨습니다 9,800원"), prefs: Preferences(), now: noon))
    #expect(!x.selectable && !x.confirmed && x.value == 9800)
    #expect(Parser.parse(Notice(body: "봄상점 이용하셨습니다 9,800원 할인 쿠폰"), prefs: Preferences(), now: noon) == nil)
}
@Test func brandTotalsUseOriginalRows() {
    let rows = [named("스타벅스 강남점"), named("에스씨케이컴퍼니"), named("Starbucks"), named("동네커피")]
    var filter = Filter()
    filter.brand = "스타벅스"
    let selected = Ledger(rows: rows).list(noon, filter, now: noon, analysis: true)
    #expect(selected.count == 3 && Totals(selected).spend == 37500)
    #expect(Set(selected.map(\.merchant)) == Set(rows.prefix(3).map(\.merchant)))
}

@Test func reviewStaleWhenAnotherSourceArrives() throws {
    var book = Ledger()
    _ = try book.ingest(card)
    var n = card
    n.source = "토스"
    _ = try book.ingest(n)
    let group = try #require(NoticeBundle(book.rows[1], visible: book.rows))
    n.source = "거래 문자"
    _ = try book.ingest(n)
    #expect(throws: LedgerError.changed) { try book.confirmBundle(group) }
    #expect(book.inbox.count == 3 && Totals(book.rows).spend == 0)
}
@Test func previewCannotOverwriteNewRefund() throws {
    var book = Ledger()
    let row = sample()
    try book.put(row)
    let preview = try EditRequest("봄식당 통계 제외", book: book, selected: noon, now: noon)
    var refund = sample(.refund, 3000)
    refund.original = row.id
    try book.put(refund)
    let snapshot = book
    #expect(throws: LedgerError.changed) { try book.performEdit(preview) }
    #expect(book == snapshot)
}
@Test func filteredReportsDoNotSuggestBudget() {
    let book = Ledger(rows: [
        sample(), sample(date: Seoul.offset(noon, -1)), sample(date: Seoul.offset(noon, -2)),
    ])
    var filter = Filter()
    filter.fixed = false
    let report = MonthlyReview(book, month: noon, filter: filter, now: noon)
    #expect(report.typical == nil && report.pace == nil && report.spend == 12500)
}
@Test func receiptCategoryEditCannotOverwriteSplit() throws {
    var item = sample()
    item.parts = [PurchasePart(name: "우유", category: "장보기", amount: item.value)]
    let book = Ledger(rows: [item])
    #expect(throws: RequestError.empty) {
        try EditRequest("봄식당 카페로 변경", book: book, selected: noon, now: noon)
    }
    let before = try JSONEncoder().encode(sample())
    let old = try JSONDecoder().decode(Entry.self, from: before)
    #expect(old.parts == nil && old.wasCorrected == nil)
}

@Test func plainLanguageTotalsCommandsKeepTheSamePreview() throws {
    var book = Ledger()
    try book.put(sample())
    let old = try EditRequest("봄식당 통계에서 제외해줘", book: book, selected: noon, now: noon)
    let omit = try EditRequest("봄식당 합계에서 빼줘", book: book, selected: noon, now: noon)
    #expect(omit.action == old.action && omit.targets == old.targets)
    #expect(omit.after.spend == 0)
    _ = try book.performEdit(omit)
    let restore = try EditRequest("봄식당 합계에 넣어줘", book: book, selected: noon, now: noon)
    #expect(restore.action == .exclude(false))
    #expect(restore.after.spend == old.before.spend)
}
