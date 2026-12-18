import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

private let sms = Notice(title: "가을마트", body: "카드 승인 7,300원", source: "거래 문자", time: noon + 30)

@Test func proposalsStayLocalThroughEditAndReopen() throws {
    var b = Ledger()
    _ = try b.receive(card)
    _ = try b.receive(sms)
    var first = b.rows[0]
    first.amount = 13000
    first.category = "기타"
    _ = try b.revise(first)
    let restored = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode(b.rows))
    b = Ledger(rows: restored, prefs: b.prefs)
    #expect(b.list(noon, now: noon + 100).isEmpty)
    #expect(Totals(b.rows, include: true).spend == 0 && b.questions.count == 2)
    #expect(b.rows.allSatisfy { !$0.pending })
    #expect(try UploadPlan(ledger: b, matrix: [UploadPlan.columns]).versions.isEmpty)
    let selection = [b.rows[0]]
    let undo = try b.confirm(selection)
    #expect(Totals(b.rows).spend == 13000 && b.inbox.count == 1)
    #expect(try UploadPlan(ledger: b, matrix: [UploadPlan.columns]).writes.count == 1)
    #expect(throws: LedgerError.changed) { try b.confirm(selection) }
    try b.undo(undo)
    #expect(b.questions.count == 2 && Totals(b.rows).spend == 0)
    #expect(b.rows[0].category == "기타" && b.rows[0].value == 13000)
}
@Test func newNotificationDoesNotJoinCurrentReview() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let scope = b.reviewScope(nil)
    _ = try b.receive(sms)
    let reviewed = b.reviewItems(scope)
    #expect(reviewed.count == 1)
    _ = try b.confirm(reviewed)
    #expect(b.inbox.first?.source == "거래 문자")
    #expect(Totals(b.rows).spend == 12500)
}
@Test func atomicStaleSelectionAndDoubleTap() throws {
    var b = Ledger()
    _ = try b.receive(card)
    _ = try b.receive(sms)
    let displayed = b.rows
    var corrected = b.rows[1]
    corrected.amount = 8800
    _ = try b.revise(corrected)
    let saved = b
    #expect(throws: LedgerError.changed) { try b.confirm(displayed) }
    #expect(b == saved)
    #expect(throws: LedgerError.changed) { try b.confirm([displayed[0], displayed[0]]) }
    #expect(b == saved)
    #expect(throws: CaptureError.review) { try b.confirm([]) }
}
@Test func ocrAndPushUseOneGate() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let rows = [
        Candidate(row: sample(), page: 1),
        Candidate(row: sample(.expense, 8800), page: 2, warnings: ["날짜 확인"]),
    ]
    let ids = try b.proposeCaptures(rows)
    #expect(b.reviewItems(ids).count == 2 && b.reviewItems(ids).allSatisfy { !$0.selectable })
    #expect(b.questions.count == 3 && b.rows[1].review == .duplicate)
    #expect(throws: LedgerError.changed) { try b.confirm([b.rows[2]]) }
    var fixed = b.rows[2]
    fixed.date = noon - 86400
    _ = try b.revise(fixed)
    #expect(b.rows[2].selectable && b.rows[2].proposal?.page == 2)
    #expect(Totals(b.rows).spend == 0)
    _ = try b.confirm(b.reviewItems(ids).filter(\.selectable))
    #expect(Totals(b.rows).spend == 8800 && b.inbox.count == 2)
}
@Test func duplicateFoundAfterManualEntry() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let ids = b.reviewScope(nil)
    try b.put(sample())
    #expect(throws: CaptureError.changed) { try b.confirm(b.reviewItems(ids)) }
    try b.recheck(ids)
    #expect(b.inbox.first?.review == .duplicate)
    var other = b.rows[0]
    other.review = .ready
    other.duplicateOf = nil
    _ = try b.revise(other)
    #expect(Totals(b.rows).spend == 12500)
    _ = try b.confirm(b.reviewItems(ids))
    #expect(Totals(b.rows).spend == 25000)
}
@Test func invalidRefundRollsBackAll() throws {
    var b = Ledger()
    try b.put(sample())
    _ = try b.receive(Notice(title: "봄식당", body: "취소 8,000원", time: noon))
    _ = try b.receive(Notice(title: "봄식당", body: "취소 5,000원", time: noon + 1))
    let original = b
    #expect(throws: LedgerError.refund) { try b.confirm(b.inbox) }
    #expect(b == original && Totals(b.rows).spend == 12500)
}
@Test func proposalExclusionAndUndo() throws {
    var b = Ledger()
    _ = try b.receive(card)
    var removed = b.rows[0]
    removed.deleted = true
    let undo = try b.revise(removed)
    #expect(b.inbox.isEmpty && !b.rows[0].pending)
    try b.undo(undo)
    #expect(b.questions.count == 1 && !b.rows[0].confirmed && !b.rows[0].pending)
}
@Test func quizUsesOnlyConfirmedExpensesAndAvoidsTies() throws {
    var cafe = sample()
    cafe.category = "카페"
    var hidden = cafe
    hidden.excluded = true
    var draft = cafe
    draft.proposal = Proposal()
    let rows = [sample(), cafe, hidden, draft, sample(.income)]
    #expect(SpendingQuiz(rows) == nil)
    let q = try #require(SpendingQuiz(rows + [sample()]))
    #expect(q.correct("식비") && !q.correct("카페"))
    #expect(q.counts["카페"] == 1)
    #expect(SpendingQuiz(rows, includeExcluded: true)?.correct("카페") == true)
}

@Test func batchClassificationStaysDraftAndReverses() throws {
    var b = Ledger()
    _ = try b.receive(card)
    _ = try b.receive(sms)
    let before = b.questions
    let undo = try b.classifyProposals(before, as: "교통")
    #expect(b.inbox.count == 2 && b.rows.allSatisfy { $0.category == "교통" && !$0.pending })
    #expect(throws: LedgerError.changed) { try b.confirm(before) }
    try b.undo(undo)
    #expect(b.questions.map(\.category) == before.map(\.category))
    #expect(Totals(b.rows).spend == 0)
}
@Test func confirmationUndoHandlesLostSheetResponse() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let reversal = try b.confirm(b.questions)
    let first = try UploadPlan(ledger: b, matrix: [UploadPlan.columns])
    try b.undo(reversal)
    let matrix: [[Any]] = [UploadPlan.columns, try #require(first.writes.first?.cells)]
    let second = try UploadPlan(ledger: b, matrix: matrix)
    let cells = try #require(second.writes.first?.cells)
    #expect(cells[12] as? Bool == true)
    #expect(cells.prefix(8).allSatisfy { ($0 as? String) == "" })
    #expect(b.questions.count == 1)
}

@Test func swipeRequiresHorizontalRelease() {
    #expect(ProposalSwipe.direction(x: 87, y: 0) == nil)
    #expect(ProposalSwipe.direction(x: -87, y: 0) == nil)
    #expect(ProposalSwipe.direction(x: 130, y: 115) == nil)
    #expect(ProposalSwipe.direction(x: -140, y: -250) == nil)
    #expect(ProposalSwipe.direction(x: -88, y: 5) == .exclude)
    #expect(ProposalSwipe.direction(x: 88, y: -30) == .confirm)
}
@Test func swipeDuplicatePreservesOriginalAndUndoesBothWays() throws {
    var b = Ledger()
    try b.put(sample())
    _ = try b.receive(card)
    let original = b.rows[0]
    let duplicate = b.rows[1]
    #expect(duplicate.simpleDuplicate)
    let left = try b.swipe(.exclude, row: duplicate, prior: original)
    #expect(b.inbox.isEmpty && b.rows[0] == original && !b.rows[1].pending)
    #expect(Totals(b.rows).spend == 12500)
    try b.undo(left)
    let restored = b.rows[1]
    #expect(restored.duplicateOf == original.id)
    let right = try b.swipe(.confirm, row: restored, prior: original)
    #expect(b.rows[0] == original && Totals(b.rows).spend == 25000)
    #expect(throws: LedgerError.changed) { try b.swipe(.confirm, row: restored, prior: original) }
    try b.undo(right)
    #expect(b.rows[1].simpleDuplicate && b.rows[1].duplicateOf == original.id)
    #expect(Totals(b.rows).spend == 12500)
}
@Test func swipingDuplicateLeavesUnconfirmedPriorLocal() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let prior = b.rows[0]
    let ids = try b.proposeCaptures([Candidate(row: sample(), page: 1)])
    let dup = try #require(b.reviewItems(ids).first)
    let action = try b.swipe(.exclude, row: dup, prior: prior)
    #expect(b.questions == [prior] && Totals(b.rows).spend == 0)
    try b.undo(action)
    _ = try b.swipe(.confirm, row: prior, prior: nil)
    let saved = b
    #expect(throws: LedgerError.changed) { try b.swipe(.exclude, row: b.rows[1], prior: prior) }
    #expect(saved == b && b.questions.count == 1)
}
@Test func swipeOneAndGuardUnresolvedOrStaleRows() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let ids = try b.proposeCaptures([Candidate(row: sample(.expense, 1230), page: 2, warnings: ["날짜 확인"])])
    let warning = try #require(b.reviewItems(ids).first)
    #expect(throws: CaptureError.review) { try b.swipe(.confirm, row: warning, prior: nil) }
    let snapshot = b.rows[0]
    let confirmed = try b.swipe(.confirm, row: snapshot, prior: nil)
    #expect(b.inbox.count == 1 && Totals(b.rows).spend == 12500)
    #expect(throws: LedgerError.changed) { try b.swipe(.exclude, row: snapshot, prior: nil) }
    try b.undo(confirmed)
    #expect(b.questions.count == 2)
    #expect(throws: LedgerError.changed) { try b.swipe(.confirm, row: snapshot, prior: nil) }
}
@Test func separateDuplicateDoesNotBlockTheOriginalProposal() throws {
    var b = Ledger()
    _ = try b.receive(card)
    _ = try b.receive(Notice(title: "봄식당", body: "카드 승인 12,500원", source: "토스", time: noon + 45))
    let original = b.rows[0]
    _ = try b.swipe(.confirm, row: b.rows[1], prior: original)
    #expect(b.rows[0] == original && b.inbox.count == 1)
    b.rows = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode(b.rows))
    _ = try b.swipe(.confirm, row: original, prior: nil)
    #expect(b.questions.isEmpty && Totals(b.rows).spend == 25000)
}
