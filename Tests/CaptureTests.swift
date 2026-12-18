import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

private func capture(_ rows: [String], _ profile: CaptureProfile = .automatic) -> [Candidate] {
    let blocks = rows.enumerated().map {
        CaptureText(text: $0.element, x: 0.1, y: Double($0.offset) * 0.04, height: 0.024)
    }
    return CaptureParser.parse(blocks, profile: profile, base: noon, page: 1, prefs: Preferences(), now: noon)
}
@Test func tossGrid() throws {
    let blocks = [
        CaptureText(text: "토스", x: 0.1, y: 0.1, height: 0.02),
        CaptureText(text: "12월 16일 (수)", x: 0.1, y: 0.2, height: 0.02),
        CaptureText(text: "−12,500원", x: 0.8, y: 0.3, height: 0.021),
        CaptureText(text: "봄식당", x: 0.1, y: 0.301, height: 0.02),
        CaptureText(text: "15:32", x: 0.1, y: 0.33, height: 0.018),
        CaptureText(text: "잔액 1,234,567원", x: 0.8, y: 0.33, height: 0.018),
        CaptureText(text: "월급", x: 0.1, y: 0.4, height: 0.02),
        CaptureText(text: "+3,000,000원", x: 0.8, y: 0.4, height: 0.02),
    ]
    let batch = CaptureParser.parse(
        blocks.reversed(), profile: .automatic, base: noon, page: 1, prefs: Preferences(), now: noon)
    try #require(batch.count == 2)
    #expect(batch[0].row.merchant == "봄식당")
    #expect(batch[0].row.category == "식비" && batch[0].row.kind == .expense)
    #expect(batch[0].row.amount == 12500 && batch[1].row.kind == .income)
    #expect(batch[0].row.date == day("2026-12-16T15:32:00"))
    #expect(batch[1].row.source == "토스 캡처")
}
@Test func bankRows() throws {
    let examples: [(CaptureProfile, String)] = [
        (.kb, "12.16 13:20 출금 봄식당 12,500원 잔액 42,500원"),
        (.shinhan, "12/16 13:20 봄식당 출금 12,500"),
        (.kakao, "2026.12.16 13:20 봄식당 -12,500원"),
        (.hyundai, "12월 16일 13:20 봄식당 일시불 12,500원"),
        (.samsung, "12.16 13:20 봄식당 12,500원"),
    ]
    for (profile, text) in examples {
        let batch = capture([text], profile)
        let entry = try #require(batch.first)
        #expect(entry.row.amount == 12500 && entry.row.merchant == "봄식당")
        #expect(entry.row.date == day("2026-12-16T13:20:00"))
        #expect(entry.row.kind == .expense)
        #expect(entry.selected)
    }
}
@Test func excludeSummaryRows() {
    let batch = capture([
        "이번 달 사용 금액 250,000원", "잔액 130,000원", "거래 후 잔액 41,500원", "총 이용금액 21,000원", "인증번호 999999",
        "합계 125,000원", "계좌번호 123-4567-8900",
    ])
    #expect(batch.isEmpty)
}
@Test func reviewAmbiguous() throws {
    let batch = capture(["봄식당 4,000원", "12월 16일", "김민수 송금 −50,000원", "베이커리 6,000원", "마켓 +10,000원 20,000원"])
    #expect(batch.count == 4)
    #expect(batch.allSatisfy { !$0.selected && !$0.ready })
}
@Test func cardRefundNotIncome() throws {
    let batch = capture(["현대카드", "2026년 12월", "16일", "카페 가을 8,000원", "카페 가을 승인취소 2,000원"])
    try #require(batch.count == 2)
    #expect(batch[0].row.kind == .expense && batch[1].row.kind == .refund)
    var ledger = Ledger()
    _ = try ledger.proposeCaptures(batch)
    _ = try ledger.confirm(ledger.questions.filter(\.selectable))
    #expect(ledger.inbox.count == 1 && Totals(ledger.rows).spend == 8000)
}
@Test func multipleCaptureAndUndo() throws {
    var ledger = Ledger()
    let batch = capture(["12월 16일", "봄식당 -12,500원", "커피집 -5,000원"])
    let checked = ledger.checked(batch + capture(["12월 16일", "커피집 -5,000원"]))
    #expect(checked.filter(\.selected).count == 2 && checked.last?.duplicate != nil)
    _ = try ledger.proposeCaptures(checked)
    let action = try ledger.confirm(ledger.questions.filter(\.selectable))
    #expect(Totals(ledger.rows).spend == 17500)
    #expect(ledger.checked(batch).allSatisfy { !$0.selected })
    try ledger.undo(action)
    #expect(Totals(ledger.rows).spend == 0)
}
@Test func duplicateDuringReview() throws {
    var ledger = Ledger()
    let batch = ledger.checked(capture(["12월 16일", "커피집 -5,000원", "봄식당 -12,500원"]))
    _ = try ledger.proposeCaptures(batch)
    let selection = ledger.questions.filter(\.selectable)
    try ledger.put(sample(date: day("2026-12-16T14:20:00")))
    #expect(throws: CaptureError.changed) { _ = try ledger.confirm(selection) }
    #expect(ledger.rows.filter(\.confirmed).count == 1)
}
@Test func sourceVocabulary() throws {
    let inputs: [(CaptureProfile, String, Kind)] = [
        (.toss, "김민수 보냈어요 20,000원", .transfer),
        (.kakao, "이체입금 홍길동 80,000원", .income), (.kb, "전자금융출금 이영희 70,000원", .transfer),
        (.shinhan, "전자금융입금 월급 1,500,000원", .income), (.samsung, "카페 매출취소 8,000원", .refund),
    ]
    for (profile, line, kind) in inputs {
        let item = try #require(capture(["12월 16일", line], profile).first)
        #expect(item.row.kind == kind)
        if kind == .transfer { #expect(!item.selected) }
    }
}
@Test func photoThenIncomingNotice() throws {
    var ledger = Ledger()
    let batch = capture(["12월 17일", "봄식당 -12,500원"])
    _ = try ledger.proposeCaptures(batch)
    _ = try ledger.confirm(ledger.questions.filter(\.selectable))
    _ = try ledger.receive(card, now: noon)
    #expect(ledger.inbox.first?.review == .duplicate)
    #expect(Totals(ledger.rows).spend == 12500)
}
@Test func warningOnLowConfidenceAndStrayHeadings() throws {
    let input = [CaptureText(text: "12월 16일 토끼식당 -5,000원", x: 0, y: 0.1, height: 0.03, confidence: 0.4)]
    let first = try #require(
        CaptureParser.parse(input, profile: .bank, base: noon, page: 1, prefs: Preferences(), now: noon).first
    )
    #expect(!first.selected && first.row.merchant == "토끼식당")
    #expect(capture(["총 98,000원", "결제금액 99,000원", "청구금액 45,900원"], .hyundai).isEmpty)
}
@Test func timeAndCancelOnSecondLine() throws {
    let batch = capture(["12월 16일", "12:10 봄식당 16,000원", "승인취소"], .hyundai)
    #expect(batch.first?.row.kind == .refund)
}
@Test func reviewUncertainDate() throws {
    let boxes = [
        CaptureText(text: "12월 16일", x: 0, y: 0.2, height: 0.02, confidence: 0.4),
        CaptureText(text: "가을마트 -12,000원", x: 0, y: 0.25, height: 0.02),
    ]
    let rows = CaptureParser.parse(
        boxes, profile: .toss, base: noon, page: 1, prefs: Preferences(), now: noon)
    #expect(rows.first?.selected == false)
}

@Test func sameStoreRepeatedPurchases() throws {
    var book = Ledger()
    let date = day("2026-12-16T12:30:00")
    try book.put(sample(date: date))
    try book.put(sample(date: date + 90))
    var batch = book.checked(capture(["12월 16일", "봄식당 -12,500원"]))
    try #require(batch.count == 1)
    #expect(batch[0].matchingIDs.count == 2 && !batch[0].selected)
    batch[0].approvedMatches = Set(batch[0].matchingIDs)
    batch[0].selected = true
    _ = try book.proposeCaptures(batch)
    #expect(book.inbox.first?.review == .duplicate)
    for _ in 0..<2 {
        var separate = try #require(book.inbox.first)
        separate.duplicateOf = nil
        separate.review = .ready
        _ = try book.revise(separate)
    }
    _ = try book.confirm(book.questions.filter(\.selectable))
    #expect(book.rows.count == 3)
}
