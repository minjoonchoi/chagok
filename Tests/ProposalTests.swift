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
    #expect(b.rows.allSatisfy { !$0.confirmed })
    #expect(SheetArchive(b).rows.isEmpty)
    let selection = [b.rows[0]]
    let undo = try b.confirm(selection)
    #expect(Totals(b.rows).spend == 13000 && b.inbox.count == 1)
    #expect(SheetArchive(b).rows.count == 1)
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
    #expect(b.inbox.isEmpty)
    try b.undo(undo)
    #expect(b.questions.count == 1 && !b.rows[0].confirmed)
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
    #expect(b.inbox.count == 2 && b.rows.allSatisfy { $0.category == "교통" && !$0.confirmed })
    #expect(throws: LedgerError.changed) { try b.confirm(before) }
    try b.undo(undo)
    #expect(b.questions.map(\.category) == before.map(\.category))
    #expect(Totals(b.rows).spend == 0)
}
@Test func undoDoesNotAlterAnExportedSnapshot() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let reversal = try b.confirm(b.questions)
    let copy = SheetArchive(b)
    try b.undo(reversal)
    #expect(copy.rows.count == 1 && SheetArchive(b).rows.isEmpty && b.questions.count == 1)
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
    #expect(b.inbox.isEmpty && b.rows[0] == original)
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

@Test func kindPresetIsDraftUntilSwipeAndSurvivesReload() throws {
    for kind: Kind in [.income, .transfer, .settlement, .expense] {
        var b = Ledger()
        _ = try b.receive(card)
        let before = b.rows[0]
        _ = try b.pickKind(kind, for: before)
        b.rows = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode(b.rows))
        let row = b.rows[0]
        #expect(row.kind == kind && row.selectable && row.proposal?.pickedKind == kind)
        #expect(row.category == before.category && row.amount == before.amount && row.source == before.source)
        #expect(SheetArchive(b).rows.isEmpty && Totals(b.rows).net == 0)
        #expect(throws: LedgerError.changed) { try b.pickKind(.transfer, for: before) }
        let undo = try b.swipe(.confirm, row: row, prior: nil)
        #expect(Totals(b.rows).spend == (kind == .expense ? 12500 : 0))
        #expect(Totals(b.rows).income == (kind == .income ? 12500 : 0))
        #expect(SheetArchive(b).rows.first?.kind == kind)
        #expect(throws: LedgerError.changed) { try b.pickKind(.income, for: b.rows[0]) }
        try b.undo(undo)
        #expect(b.questions.first?.kind == kind && b.questions.first?.selectable == true)
    }
}

@Test func kindChoiceOnlyClearsTypeWarnings() throws {
    var b = Ledger()
    let warnings = ["수입·지출 확인", "거래 구분 확인", "날짜 확인", "금액 후보 여러 개"]
    _ = try b.proposeCaptures([Candidate(row: sample(), page: 3, warnings: warnings)])
    let old = b.rows[0]
    #expect(old.needsKindChoice)
    let undo = try b.pickKind(.income, for: old)
    #expect(b.rows[0].proposal?.warnings == ["날짜 확인", "금액 후보 여러 개"])
    #expect(!b.rows[0].needsKindChoice && !b.rows[0].selectable && b.rows[0].proposal?.page == 3)
    #expect(throws: CaptureError.review) { try b.swipe(.confirm, row: b.rows[0], prior: nil) }
    try b.undo(undo)
    #expect(b.rows[0].kind == .expense && b.rows[0].proposal == old.proposal)
}

@Test func typeOnlyQuestionCanAcceptInferredKind() throws {
    var b = Ledger()
    _ = try b.proposeCaptures([Candidate(row: sample(), page: 1, warnings: ["수입·지출 확인"])])
    _ = try b.pickKind(.expense, for: b.rows[0])
    #expect(b.rows[0].selectable && !b.rows[0].confirmed)
    var missing = sample()
    missing.amount = nil
    missing.review = .amount
    missing.proposal = Proposal()
    try b.put(missing)
    _ = try b.pickKind(.income, for: missing)
    #expect(b.rows[1].review == .amount && !b.rows[1].selectable)
}

@Test func presetPreservesDuplicateUntilExplicitDecision() throws {
    var b = Ledger()
    try b.put(sample())
    _ = try b.receive(card)
    let prior = b.rows[0]
    _ = try b.pickKind(.income, for: b.rows[1])
    let changed = b.rows[1]
    #expect(changed.review == .duplicate && changed.duplicateOf == prior.id && !changed.selectable)
    #expect(throws: LedgerError.changed) { try b.confirm([changed]) }
    let undo = try b.swipe(.confirm, row: changed, prior: prior)
    #expect(b.rows[0] == prior && Totals(b.rows).income == 12500)
    try b.undo(undo)
    _ = try b.swipe(.exclude, row: b.rows[1], prior: prior)
    #expect(b.rows[0] == prior && Totals(b.rows).income == 0)
}

@Test func presetRechecksPotentialNewDuplicate() throws {
    var b = Ledger()
    try b.put(sample(.income))
    _ = try b.receive(card)
    #expect(b.rows[1].selectable)
    _ = try b.pickKind(.income, for: b.rows[1])
    #expect(b.rows[1].review == .duplicate && b.rows[1].duplicateOf == b.rows[0].id)
}

@Test func refundPresetChecksParentAndDoesNotOverwriteDraft() throws {
    var b = Ledger()
    try b.put(sample())
    let base = b.rows[0]
    _ = try b.receive(Notice(title: "봄식당", body: "카드 승인 3,000원", time: noon + 600))
    let draft = b.rows[1]
    #expect(b.suggestedOriginal(for: draft) == base)
    _ = try b.pickKind(.refund, for: draft, original: base)
    #expect(b.rows[1].original == base.id && Totals(b.rows).spend == 12500)
    _ = try b.pickKind(.expense, for: b.rows[1])
    #expect(b.rows[1].original == nil && b.rows[1].category == draft.category)
    try b.put(sample(date: noon - 800))
    #expect(b.suggestedOriginal(for: b.rows[1]) == nil)
    let original = b.rows[2]
    _ = try b.pickKind(.refund, for: b.rows[1], original: original)
    _ = try b.swipe(.confirm, row: b.rows[1], prior: nil)
    #expect(Totals(b.rows).spend == 22000 && b.available(original.id) == 9500)
}

@Test func presetRejectsMissingStaleAndExcessiveRefunds() throws {
    var b = Ledger()
    try b.put(sample(.expense, 1000))
    let base = b.rows[0]
    _ = try b.receive(card)
    let draft = b.rows[1]
    #expect(throws: LedgerError.refund) { try b.pickKind(.refund, for: draft) }
    #expect(throws: LedgerError.refund) { try b.pickKind(.refund, for: draft, original: base) }
    var larger = base
    larger.amount = 13000
    try b.put(larger)
    #expect(throws: LedgerError.refund) { try b.pickKind(.refund, for: draft, original: base) }
    #expect(b.rows[1] == draft)
}
