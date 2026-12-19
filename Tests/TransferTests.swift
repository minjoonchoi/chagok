import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

private func bank(
    _ incoming: Bool, _ seconds: Double = 0, peer: String = "김민서", source: String? = nil,
    suffix: String? = nil
) -> Notice {
    let key = suffix ?? (incoming ? "2222" : "1111")
    let verb = incoming ? "입금" : "출금"
    return Notice(
        title: peer, body: "계좌 **\(key) \(verb) 50,000원", source: source ?? (incoming ? "카카오뱅크" : "신한은행"),
        time: noon + seconds)
}
private func trained() throws -> Ledger {
    var b = Ledger()
    _ = try b.receive(bank(false))
    _ = try b.receive(bank(true, 60))
    _ = try b.resolve(b.rows[0], b.rows[1], remember: true)
    _ = try b.confirm(b.questions.filter(\.selectable))
    return b
}
@Test func pairApprovalAndUndo() throws {
    var b = Ledger()
    _ = try b.receive(bank(true, 180))
    _ = try b.receive(bank(false))
    #expect(b.questions.count == 1 && b.inbox.count == 2)
    #expect(b.prefs.directory.accounts.count == 2)
    #expect(b.prefs.directory.accounts.values.allSatisfy { !$0.owned })
    #expect(SheetArchive(b).rows.isEmpty)
    let pairing = try b.resolve(b.rows[0], b.rows[1], remember: true)
    #expect(b.prefs.directory.rules.count == 1)
    #expect(b.prefs.directory.accounts.values.allSatisfy { $0.owned })
    #expect(b.list(noon, now: noon + 200).isEmpty)
    let action = try b.confirm(b.questions.filter(\.selectable))
    #expect(b.list(noon, now: noon + 200).count == 1 && b.rows.count == 2)
    #expect(Totals(b.rows, include: true).spend == 0 && Totals(b.rows, include: true).income == 0)
    let export = SheetArchive(b)
    #expect(export.rows.count == 1 && export.rows.first?.excluded == true)
    try b.undo(action)
    #expect(b.inbox.count == 2 && b.rows[0].linked && pairing.after.count == 2)
    #expect(SheetArchive(b).rows.isEmpty)
}
@Test func trainedAutoAndDisconnect() throws {
    var b = try trained()
    _ = try b.receive(bank(true, 600))
    _ = try b.receive(bank(false, 645))
    #expect(b.questions.count == 1 && b.rows.last?.confirmed == false)
    _ = try b.confirm(b.questions.filter(\.selectable))
    #expect(b.inbox.isEmpty && b.rows.last?.move?.automatic == true)
    var invalid = b.rows[3]
    invalid.deleted = true
    #expect(throws: LedgerError.changed) { try b.put(invalid) }
    let action = try b.unlink(b.rows[3])
    #expect(b.questions.count == 2 && b.prefs.directory.rules.isEmpty)
    #expect(b.rows[2].kind == .income && b.rows[3].kind == .transfer)
    try b.undo(action)
    #expect(b.inbox.isEmpty && b.prefs.directory.rules.count == 1)
}
@Test func ambiguousOrUntrusted() throws {
    var b = try trained()
    _ = try b.receive(bank(false, 600))
    _ = try b.receive(bank(false, 635, source: "국민은행", suffix: "4444"))
    _ = try b.receive(bank(true, 675))
    #expect(b.inbox.count == 3 && b.matches(b.rows[4]).count == 2)
    #expect(b.uniquePartner(b.rows[2]) == nil)
    var c = try trained()
    _ = try c.receive(bank(false, 600, peer: "이민서"))
    _ = try c.receive(bank(true, 660))
    #expect(c.inbox.count == 2)
    _ = try c.resolve(c.rows[2], c.rows[3], separate: true)
    #expect(c.questions.count == 2)
}
@Test func noGuessingFromTimeOrBankAlone() throws {
    var b = try trained()
    var a = bank(false, 600)
    a.body = "출금 50,000원"
    _ = try b.receive(a)
    _ = try b.receive(bank(true, 690))
    #expect(b.inbox.count == 2 && b.rows[2].move?.account == nil)
    #expect(TransferRule(b.rows[2], b.rows[3]) == nil)
    _ = try b.receive(bank(false, 1000))
    _ = try b.receive(bank(true, 1181))
    #expect(b.matches(b.rows[4]).isEmpty)
    #expect(BankAccount.detect("계좌 1234567890123", source: "신한은행") == nil)
    #expect(BankAccount.detect("받는 계좌 **1234", source: "신한은행") == nil)
    #expect(BankAccount.detect("계좌 **1234", source: "토스") == nil)
}
@Test func cancelOwnership() throws {
    var b = try trained()
    var account = try #require(b.prefs.directory.accounts.values.first)
    account.owned = false
    b.prefs.directory.save(account)
    #expect(b.prefs.directory.rules.isEmpty)
    _ = try b.receive(bank(false, 400))
    _ = try b.receive(bank(true, 420))
    #expect(b.inbox.count == 2)
}
@Test func tossBankAndSMSBeforePairing() throws {
    var b = Ledger()
    _ = try b.receive(bank(false))
    _ = try b.receive(bank(false, 10, source: "토스"))
    _ = try b.receive(bank(false, 20, source: "거래 문자"))
    _ = try b.receive(bank(true, 30))
    #expect(b.rows[1].duplicateOf == b.rows[0].id && b.rows[2].duplicateOf == b.rows[0].id)
    #expect(b.questions.count == 3)
    _ = try b.resolve(b.rows[0], b.rows[3])
    _ = try b.confirm(b.questions.filter(\.selectable))
    #expect(b.inbox.allSatisfy { $0.review == .duplicate })
    #expect(SheetArchive(b).rows.count == 1)
}
@Test func tossAndIssuerDifferentMerchants() throws {
    let toss = Notice(title: "토스페이 봄식당 강남점", body: "결제 12,500원", source: "토스", time: noon + 45)
    for notices in [[toss, card], [card, toss]] {
        var b = Ledger()
        for n in notices { _ = try b.receive(n) }
        _ = try b.confirm(b.questions.filter(\.selectable))
        #expect(b.inbox.first?.duplicateOf == b.rows[0].id)
        #expect(Totals(b.rows).spend == 12500)
        #expect(SheetArchive(b).rows.count == 1)
        var another = b.rows[1]
        another.review = .ready
        another.duplicateOf = nil
        _ = try b.revise(another)
        let undo = try b.confirm(b.questions.filter(\.selectable))
        #expect(Totals(b.rows).spend == 25000)
        try b.undo(undo)
        #expect(Totals(b.rows).spend == 12500)
    }
}
@Test func ocrAndNoticePairRestore() throws {
    var b = try trained()
    _ = try b.receive(bank(false, 600))
    let lines = ["카카오뱅크", "계좌 **2222", "12월 17일", "12:14 입금 김민서 50,000원"].enumerated().map {
        CaptureText(text: $0.element, x: 0.1, y: Double($0.offset) * 0.05, height: 0.02)
    }
    let batch = CaptureParser.parse(
        lines, profile: .kakao, base: noon, page: 1, prefs: b.prefs, now: noon + 900)
    let candidate = try #require(batch.first)
    #expect(candidate.row.move?.account == "카카오뱅크 •2222")
    _ = try b.proposeCaptures(batch)
    let undo = try b.confirm(b.questions.filter(\.selectable))
    #expect(b.rows[2].linked && b.rows[3].shadow)
    try b.undo(undo)
    #expect(b.inbox.count == 2 && b.rows[2].linked && !b.rows[3].deleted)
}
@Test func crossSourceCaptureDuplicate() throws {
    var b = Ledger()
    _ = try b.receive(card)
    let tokens = [CaptureText(text: "12.17 12:04 봄식당 강남점 12,500원", x: 0.1, y: 0.1, height: 0.02)]
    let batch = CaptureParser.parse(
        tokens, profile: .hyundai, base: noon, page: 1, prefs: b.prefs, now: noon + 500)
    #expect(b.checked(batch).first?.duplicate == b.rows.first?.id)
}
@Test func bankWithdrawalAndCardApproval() throws {
    let debit = Notice(title: "봄식당", body: "출금 12,500원", source: "은행", time: noon + 60)
    for list in [[debit, card], [card, debit]] {
        var b = Ledger()
        for notice in list { _ = try b.receive(notice) }
        #expect(b.rows.last?.review == .duplicate)
        #expect(b.rows.last?.duplicateOf == b.rows.first?.id)
    }
}
@Test func sameValueDifferentDirectionOrDate() throws {
    var b = Ledger()
    _ = try b.receive(card)
    _ = try b.receive(Notice(title: "봄식당", body: "입금 12,500원", source: "토스", time: noon + 45))
    _ = try b.receive(Notice(title: "봄식당", body: "결제 12,500원", source: "토스", time: noon + 181))
    #expect(b.rows[1].review == .incoming)
    _ = try b.confirm(b.questions.filter(\.selectable))
    #expect(Totals(b.rows).spend == 25000)
    #expect(b.rows.allSatisfy { $0.duplicateOf == nil })
}
@Test func transferStorageCompatibility() throws {
    let data = try JSONEncoder().encode(Preferences())
    #expect(try JSONDecoder().decode(Preferences.self, from: data).directory.accounts.isEmpty)
    let b = try trained()
    #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(b.prefs)) == b.prefs)
    #expect(try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode(b.rows)) == b.rows)
}
@Test func swipeProtectsBothSidesOfTransfer() throws {
    var b = Ledger()
    _ = try b.receive(bank(false))
    _ = try b.receive(bank(true, 20))
    let outgoing = b.rows[0]
    #expect(throws: LedgerError.changed) { try b.swipe(.exclude, row: outgoing, prior: nil) }
    #expect(throws: CaptureError.review) { try b.swipe(.confirm, row: outgoing, prior: nil) }
    _ = try b.resolve(outgoing, b.rows[1])
    let pair = b.rows[0]
    #expect(throws: LedgerError.changed) { try b.swipe(.exclude, row: pair, prior: nil) }
    let action = try b.swipe(.confirm, row: pair, prior: nil)
    #expect(b.questions.isEmpty && b.list(noon, now: noon + 50).count == 1 && Totals(b.rows).spend == 0)
    try b.undo(action)
    #expect(b.inbox.count == 2 && b.questions.count == 1)
}

@Test func kindPresetsProtectTransfersAndResolveOneSidedQuestions() throws {
    var b = Ledger()
    _ = try b.receive(bank(false))
    let single = b.rows[0]
    #expect(single.needsKindChoice)
    let undo = try b.pickKind(.transfer, for: single)
    #expect(b.rows[0].selectable && !b.rows[0].needsKindChoice)
    try b.undo(undo)
    _ = try b.receive(bank(true, 10))
    #expect(throws: LedgerError.changed) { try b.pickKind(.expense, for: b.rows[0]) }
    _ = try b.resolve(b.rows[0], b.rows[1])
    #expect(throws: LedgerError.changed) { try b.pickKind(.income, for: b.rows[0]) }
    _ = try b.unlink(b.rows[0])
    _ = try b.pickKind(.expense, for: b.rows[0])
    _ = try b.pickKind(.income, for: b.rows[1])
    #expect(b.questions.count == 2 && b.questions.allSatisfy(\.selectable))
}

@Test func deliveryExpandsOnlyForLearnedPairing() throws {
    let ledger = try trained()
    let transfer = ShortcutDelivery(bank(false, 600), prefs: ledger.prefs, now: noon)
    #expect(transfer.scope(in: ledger.prefs) == .all)
    #expect(transfer.scope(in: Preferences()) != .all)
    let purchase = ShortcutDelivery(card, prefs: ledger.prefs, now: noon)
    #expect(purchase.scope(in: ledger.prefs) != .all)
}
