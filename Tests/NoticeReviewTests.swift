import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

private func stage(_ text: String, source: String = "토스") throws -> (Ledger, ProposalInput?) {
    var book = Ledger()
    let notice = Notice(body: text, source: source)
    let request = try book.stageDelivery(ShortcutDelivery(notice, prefs: book.prefs, now: noon))
    return (book, request.input)
}

@Test func noticeFieldsAreKeptOnlyUntilDecision() throws {
    let notice = Notice(title: "달빛점", subtitle: "신용카드", body: "승인 6,500원\n누적 812,300원", source: "토스")
    var book = Ledger()
    _ = try book.receive(notice, now: noon)
    let data = try JSONEncoder().encode(book.rows)
    book.rows = try JSONDecoder().decode([Entry].self, from: data)
    let first = try #require(book.inbox.first)
    let preview = try #require(first.proposal?.notice)
    #expect(preview.title == "달빛점" && preview.subtitle == "신용카드")
    #expect(preview.body == "승인 6,500원\n누적 •••")
    #expect(!String(decoding: data, as: UTF8.self).contains("812,300"))
    var edit = first
    edit.amount = 6800
    edit.merchant = "바꾼 이름"
    _ = try book.revise(edit)
    #expect(book.inbox[0].proposal?.notice == preview)
    #expect(SheetArchive(book).rows.isEmpty)
    let undo = try book.swipe(.confirm, row: book.inbox[0], prior: nil)
    #expect(book.rows[0].proposal == nil && Totals(book.rows).spend == 6800)
    #expect(!String(decoding: try JSONEncoder().encode(book.rows), as: UTF8.self).contains("달빛점"))
    #expect(!String(describing: try SheetArchive(book).matrix()).contains("달빛점"))
    try book.undo(undo)
    #expect(book.inbox[0].proposal?.notice == preview)
    _ = try book.swipe(.exclude, row: book.inbox[0], prior: nil)
    #expect(book.rows[0].deleted && book.rows[0].proposal == nil)
}

@Test func sensitiveStringsNeverEnterThePreviewOrReceipt() throws {
    let msg =
        "카드 4111-2222-3333-4444 승인 125000원\n계좌번호 456-789-123456\n승인번호 AB938283\n잔액 5,334,900원\nhttps://example.test/id"
    let (book, request) = try stage(msg, source: "거래 문자")
    let row = try #require(book.rows.first)
    #expect(row.amount == 125000)
    #expect(row.proposal?.notice?.body.contains("125000원") == true)
    let encoded =
        String(decoding: try JSONEncoder().encode(book.rows), as: UTF8.self)
        + String(decoding: try JSONEncoder().encode(book.prefs), as: UTF8.self)
        + (request?.context ?? "")
    for secret in ["4111", "2222", "3333", "4444", "123456", "AB938283", "334,900", "example.test"] {
        #expect(!encoded.contains(secret))
    }
    for msg in [
        "결제 인증번호 123456 500원", "비밀번호 1234 결제 5,000원", "카드 승인 거절 25,000원", "광고 결제 7원", "이벤트에서 1,000원 받으세요",
        "이체 예정 100원",
    ] {
        let (b, job) = try stage(msg)
        #expect(b.inbox.isEmpty && job == nil)
    }
}

@Test func flexibleExpressionsAndTransferDirection() throws {
    for text in ["스타벅스에서 6,500원을 썼어요", "스타벅스 6,500원 승인 · 적립 100원", "스타벅스 6,500원 승인 · 100원 적립 예정"] {
        let (book, input) = try stage(text)
        let row = try #require(book.inbox.first)
        #expect(row.merchant == "스타벅스" && row.amount == 6500)
        #expect(row.category == "카페" && input == nil && !row.confirmed)
    }
    for (msg, incoming) in [("김민수님이 50,000원을 보냈어요", true), ("김민수에게 50,000원을 보냈어요", false)] {
        let (book, input) = try stage(msg)
        let row = try #require(book.inbox.first)
        #expect(row.move?.incoming == incoming && row.merchant == "김민수")
        #expect(input == nil && !row.selectable)
    }
    let (book, _) = try stage("스타벅스에서 6,500원이 빠져나갔어요")
    #expect(book.inbox.first?.merchant == "스타벅스" && book.inbox.first?.review == .transfer)
}

@Test func unknownWordingIsDurableBeforeModelAndRequiresHumanChoice() throws {
    var (book, job) = try stage("달빛베이커리에서 6,500원이 차감됐어요.")
    let request = try #require(job)
    #expect(request.context.contains("[금액1]") && !request.context.contains("6,500"))
    #expect(book.rows.count == 1 && book.inbox[0].needsKindChoice)
    #expect(!book.rows[0].selectable && Totals(book.rows).spend == 0)
    let original = book
    #expect(
        try !book.applyHint(ProposalHint(merchant: "허위상호", category: "없는 분류", amountIndex: 9), to: request))
    #expect(original == book)
    let hint = ProposalHint(merchant: "달빛베이커리", category: "식비", amountIndex: 1, kind: "지출")
    #expect(try book.applyHint(hint, to: request))
    let row = book.rows[0]
    #expect(row.merchant == "달빛베이커리" && row.category == "식비" && row.amount == 6500)
    #expect(row.needsKindChoice && !row.selectable && row.proposal?.suggestedKind == .expense)
    _ = try book.pickKind(.expense, for: row)
    #expect(book.inbox[0].selectable && Totals(book.rows).spend == 0)
    _ = try book.confirm(book.inbox)
    #expect(Totals(book.rows).spend == 6500)
}

@Test func ambiguousAmountsAreSuggestionsOnlyAndRecheckDuplicates() throws {
    var (book, job) = try stage("달빛점 승인 8,000원 6,000원 잔액 990,000원")
    let request = try #require(job)
    #expect(request.amounts == [8000, 6000])
    #expect(try !book.applyHint(ProposalHint(amountIndex: 990000), to: request))
    #expect(try book.applyHint(ProposalHint(amountIndex: 2), to: request))
    let row = book.inbox[0]
    #expect(row.amount == nil && !row.selectable && row.proposal?.suggestedAmount == 6000)
    #expect(throws: LedgerError.changed) { try book.pickAmount(990000, for: row) }
    try book.put(Entry(author: book.prefs.author, date: noon, amount: 8000, merchant: "달빛점"))
    let action = try book.pickAmount(8000, for: row)
    #expect(book.inbox[0].review == .duplicate && book.inbox[0].amount == 8000)
    #expect(Totals(book.rows).spend == 8000)
    try book.undo(action)
    #expect(book.inbox[0].amount == nil && book.inbox[0].proposal?.amountChoices == [8000, 6000])
}

@Test func lateResultNeverChangesUserActionsOrRules() throws {
    let (original, job) = try stage("달빛점 승인 9,000원")
    let request = try #require(job)
    let hint = ProposalHint(merchant: "달빛점", category: "식비", kind: "지출")
    let snapshot = original.rows[0]
    for action in 0...3 {
        var book = original
        switch action {
        case 0: _ = try book.confirm([snapshot])
        case 1: _ = try book.swipe(.exclude, row: snapshot, prior: nil)
        case 2: _ = try book.pickKind(.income, for: snapshot)
        default:
            var edited = snapshot
            edited.category = "육아·돌봄"
            _ = try book.revise(edited)
        }
        let after = book
        #expect(try !book.applyHint(hint, to: request))
        #expect(book == after)
    }
    var book = original
    book.prefs.rules[snapshot.key] = "보험"
    _ = try book.applyHint(hint, to: request)
    #expect(book.rows[0].category == "보험")
    var userEdit = snapshot
    userEdit.amount = 7700
    _ = try book.revise(userEdit)
    #expect(book.rows[0].amount == 7700 && book.rows[0].proposal?.notice == snapshot.proposal?.notice)
}

@Test func ocrHintsStayOnTheirOwnRows() throws {
    let lines = ["12월 16일", "달빛점 -8,500원", "솔빛점 5,000원 8,500원"]
    let tokens = lines.enumerated().map {
        CaptureText(text: $0.element, x: 0, y: Double($0.offset) * 0.12, height: 0.04)
    }
    var book = Ledger()
    let batch = CaptureParser.parse(
        tokens, profile: .hyundai, base: noon, page: 1, prefs: book.prefs, now: noon)
    try #require(batch.count == 2)
    _ = try book.proposeCaptures(batch)
    let input = try #require(ProposalInput(book.rows[0], captureLine: batch[0].modelLine))
    #expect(try book.applyHint(ProposalHint(merchant: "달빛점", category: "카페", kind: "지출"), to: input))
    #expect(book.rows[0].category == "카페" && book.rows[1].category == "미분류")
    #expect(book.rows.allSatisfy { $0.proposal?.notice == nil && !$0.confirmed })
    #expect(book.rows[1].amount == nil && book.rows[1].proposal?.amountChoices == [5000, 8500])
    _ = try book.pickAmount(5000, for: book.rows[1])
    #expect(book.rows[1].amount == 5000 && book.inbox.count == 2)
}

@Test func eventRedeliveryAndCrossSourceComparison() throws {
    var book = Ledger()
    var example = card
    example.title = "달빛점"
    example.eventKey = "fixture"
    let delivery = ShortcutDelivery(example, prefs: book.prefs, now: noon)
    let first = try book.stageDelivery(delivery)
    let repeated = try book.stageDelivery(delivery)
    #expect(first.input != nil && repeated.input == nil && book.rows.count == 1)
    _ = try book.receive(Notice(body: "달빛점 12,500원 승인", source: "거래 문자", time: noon + 5))
    #expect(book.rows[1].review == .duplicate)
    #expect(book.rows[0].proposal?.notice?.title == "달빛점")
    #expect(book.rows[1].proposal?.notice?.body == "달빛점 12,500원 승인")
    #expect(book.rows[0].proposal?.notice != book.rows[1].proposal?.notice)
}

@Test func legacyDraftDecodesWithoutNotice() throws {
    let data = Data(#"{"warnings":[],"separateFrom":[]}"#.utf8)
    let old = try JSONDecoder().decode(Proposal.self, from: data)
    #expect(old.notice == nil && old.assisted == nil && old.amountChoices == nil)
}

@Test func highlightOnlyUsesComparableConfirmedSpending() throws {
    var ledger = Ledger()
    let prior = day("2026-11-14T10:30:00")
    try ledger.put(sample(.expense, 8000, date: prior))
    try ledger.put(sample(.expense, 15000, date: day("2026-11-19T10:30:00")))
    try ledger.put(sample(.expense, 10000, date: noon))
    var excluded = sample(.expense, 90000, date: noon)
    excluded.excluded = true
    try ledger.put(excluded)
    _ = try ledger.receive(Notice(title: "가상식당", body: "120,000원 승인"), now: noon)
    let values = SpendingHighlight.candidates(ledger, month: noon, filter: Filter(), now: noon)
    #expect(values == [SpendingHighlight(category: "식비", delta: 2000, period: "지난달 같은 기간")])
    #expect(values.first?.sentence == "식비에 쓴 돈이 지난달 같은 기간보다 2,000원 늘었어요.")
    #expect(SpendingHighlight.candidates(ledger, month: noon, filter: Filter(fixed: true), now: noon).isEmpty)
    #expect(
        SpendingHighlight.candidates(ledger, month: noon, filter: Filter(includeExcluded: true), now: noon)
            .first?.delta == 92000)
}

@Test func redactionPreservesAdjacentPaymentAndRejectsHiddenCodes() throws {
    let raw = "신용카드 1234 6500원 승인\n남은 잔액 1,235,600원"
    #expect(NoticePreview.redact(raw) == "신용카드 1234 6500원 승인\n남은 잔액 •••")
    #expect(NoticePreview.redact("신용카드 1111 2222 3333 4444 6500원 승인") == "신용카드 ••• 6500원 승인")
    for text in ["승인 4500원 인\u{200B}증번호 3456", "결제 5,000원 확인 코드 1234"] {
        let (book, job) = try stage(text)
        #expect(book.inbox.isEmpty && job == nil)
    }
}

@Test func conflictingAIClassificationRequiresExplicitChoice() throws {
    var (book, job) = try stage("달빛점 승인 1,200원")
    let input = try #require(job)
    #expect(try book.applyHint(ProposalHint(kind: "수입"), to: input))
    let pending = book.inbox[0]
    #expect(pending.needsKindChoice && !pending.selectable && pending.kind == .expense)
    #expect(throws: CaptureError.review) { try book.swipe(.confirm, row: pending, prior: nil) }
    _ = try book.pickKind(.expense, for: pending)
    #expect(book.inbox[0].selectable && book.inbox[0].proposal?.suggestedKind == nil)
}
