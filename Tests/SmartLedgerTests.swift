import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

@Test func recoverMixedNotices() throws {
    for text in ["봄식당 12,500원 승인. 캐시백은 내일 지급 예정", "봄식당 KRW 12,500 승인", "봄식당 12,500 KRW 승인"] {
        let row = try #require(Parser.parse(Notice(body: text), prefs: Preferences(), now: noon))
        #expect(row.merchant == "봄식당" && row.amount == 12500 && !row.confirmed)
    }
    let row = try #require(
        Parser.parse(Notice(body: "달빛베이커리에서 6,500원이 차감됐어요. 잔액 52,000원"), prefs: Preferences(), now: noon))
    #expect(row.value == 6500 && row.needsKindChoice && !row.selectable)
    #expect(row.proposal?.notice?.text.contains("52,000") == false)
    for text in [
        "봄식당 결제 5,000원 예정. 캐시백 지급 예정", "봄식당 인증 123456 승인 KRW 12,500", "카드 결제 거절 12,500원", "오늘 잔액 5,000원",
    ] {
        #expect(Parser.parse(Notice(body: text), prefs: Preferences(), now: noon) == nil)
    }
}

@Test func digitsInNamesRemainIntact() throws {
    var book = Ledger()
    _ = try book.ingest(Notice(body: "GS25에서 4,200원 결제"), now: noon)
    let row = try #require(book.rows.first)
    #expect(row.merchant == "GS25")
    if let input = ProposalInput(row) {
        _ = try book.applyHint(ProposalHint(merchant: "GS", category: "의료"), to: input)
        #expect(book.rows.first?.merchant == "GS25")
    }
}

@Test func saveRuleOnlyOnConfirmation() throws {
    var b = Ledger()
    _ = try b.ingest(card, now: noon)
    var x = b.rows[0]
    x.category = "카페"
    x.excluded = true
    _ = try b.revise(x, remember: true)
    #expect(b.prefs.corrections == nil)
    let undo = try b.confirm(b.inbox)
    #expect(b.prefs.corrections?.count == 1)
    var next = b
    let later = day("2026-12-18T12:03:00")
    _ = try next.ingest(Notice(title: "봄식당", body: "6,000원 승인", source: card.source), now: later)
    #expect(next.inbox.first?.category == "카페" && next.inbox.first?.excluded == true)
    _ = try next.ingest(Notice(title: "봄식당", body: "7,000원 승인", source: "다른카드"), now: later)
    #expect(next.rows.last?.category == "식비")
    let data = try JSONEncoder().encode(next.prefs)
    #expect(try JSONDecoder().decode(Preferences.self, from: data).corrections == next.prefs.corrections)
    try b.undo(undo)
    #expect(b.prefs.corrections?.isEmpty != false && b.inbox.first?.proposal?.optedIn == true)
}

@Test func categoryCorrectionNeedsConsent() throws {
    var b = Ledger()
    _ = try b.ingest(card, now: noon)
    _ = try b.classifyProposals(b.inbox, as: "기타")
    #expect(b.inbox.first?.correction?.category == "기타")
    let revert = try b.rememberOnConfirmation(b.inbox[0])
    #expect(b.inbox[0].proposal?.optedIn == true)
    try b.undo(revert)
    _ = try b.confirm(b.inbox)
    #expect(b.prefs.corrections == nil)
}

@Test func rejectConflictingOptInsAtomically() throws {
    var b = Ledger()
    _ = try b.ingest(card, now: noon)
    _ = try b.ingest(Notice(title: "봄식당", body: "6,000원 승인", source: card.source), now: noon)
    for (i, var row) in b.rows.enumerated() {
        row.category = i == 0 ? "구독" : "기타"
        _ = try b.revise(row, remember: true)
    }
    let old = b
    #expect(throws: LedgerError.conflictingRules) { try b.confirm(b.inbox) }
    #expect(b == old)
}

@Test func paymentGatewayScopedToAmount() throws {
    var b = Ledger()
    _ = try b.ingest(Notice(title: "네이버페이 새가게", body: "카드 승인 10,000원"), now: noon)
    var row = b.rows[0]
    row.category = "구독"
    #expect(row.correction?.amount == 10000)
    _ = try b.revise(row, remember: true)
    _ = try b.confirm(b.inbox)
    _ = try b.ingest(Notice(title: "네이버페이 새가게", body: "카드 승인 6,000원"), now: noon)
    #expect(b.rows.last?.category != "구독")
}

@Test func askForWeekendExpenses() throws {
    let r = try #require(KoreanInput.search("지난달 주말에 2만 원 넘게 쓴 외식", month: noon, now: noon))
    #expect(r.month == day("2026-11-01T00:00:00"))
    #expect(
        r.filter.weekendOnly && r.filter.minimum == 20001 && r.filter.category == "식비"
            && r.filter.query.isEmpty)
    let sat = day("2026-11-07T12:00:00")
    let b = Ledger(rows: [
        sample(.expense, 20001, date: sat), sample(.expense, 20000, date: sat),
        sample(.expense, 21000, date: day("2026-11-06T12:00:00")),
    ])
    let rows = b.list(r.month, r.filter, now: noon)
    #expect(rows.count == 1 && Totals(rows).spend == 20001)
}
@Test func typedConditionsAreExplicit() throws {
    func parse(_ q: String) throws -> Filter {
        try #require(KoreanInput.search(q, month: noon, now: noon)).filter
    }
    let delivery = try parse("이번 달 배달비 얼마야?")
    var meal = sample()
    meal.merchant = "배달의민족"
    #expect(delivery.accepts(meal) && !delivery.accepts(sample()))
    let personal = try parse("회사 식대 제외하고 식비")
    #expect(personal.accepts(meal))
    meal.memo = "회사 식대"
    #expect(!personal.accepts(meal))
    #expect(try parse("넷플릭스 언제 결제됐지?").query == "넷플릭스")
    #expect(try parse("5천 원 미만").maximum == 4999)
}
@Test func oneLineDraftValidation() throws {
    let d = try #require(KoreanInput.draft("어제 점심 김밥 5천 원 현금", now: noon, rules: [:]))
    #expect(d.value == 5000 && d.merchant == "김밥" && d.category == "식비" && d.method == "현금")
    #expect(d.date == day("2026-12-16T12:03:00"))
    for text in [
        "내일 5천원", "주스 5,00원", "커피 500원 빵 600원", "김밥 0원", "커피 1.5만원", "결제 9999999999999만원", "인증번호 123456 5천원",
    ] {
        #expect(KoreanInput.draft(text, now: noon, rules: [:]) == nil)
    }
    let bad = TextChoice(merchant: "없는 곳", category: "구독")
    #expect(KoreanInput.draft("김밥 5000원", now: noon, rules: ["김밥": "기타"], hint: bad)?.category == "기타")
}
@Test func detectOrphanPhotoPrice() throws {
    let blocks = [
        CaptureText(text: "12월 16일", x: 0, y: 0.1, height: 0.02),
        CaptureText(text: "별가게", x: 0.1, y: 0.15, height: 0.02),
        CaptureText(text: "9,500원", x: 0.8, y: 0.21, height: 0.02),
        CaptureText(text: "잔액 92,000원", x: 0.5, y: 0.24, height: 0.02),
    ]
    let results = CaptureParser.parse(
        blocks, profile: .card, base: noon, page: 2, prefs: Preferences(), now: noon)
    try #require(results.count == 1)
    let c = results[0]
    #expect(c.nearby.map(\.text) == ["별가게"])
    var b = Ledger()
    _ = try b.proposeCaptures(results)
    let row = b.inbox[0]
    #expect(row.value == 9500 && row.proposal?.imageY == 0.21 && !row.selectable)
    let input = try #require(ProposalInput(row, captureLine: "별가게 9,500원"))
    _ = try b.applyHint(ProposalHint(merchant: "별가게"), to: input)
    #expect(!b.inbox[0].selectable && b.inbox[0].merchant == "별가게")
}
@Test func sameFileDuplicateIDsDiffer() throws {
    let sheet = try SheetArchive(Ledger(rows: [sample(), sample()])).matrix()
    let preview = try SheetImport(sheet, into: Ledger(), now: noon)
    #expect(preview.confirmedCount == 1 && preview.reviewCount == 1)
}
@Test func aliasAndDuplicateCopy() throws {
    var b = Ledger()
    _ = try b.ingest(Notice(title: "에스씨케이컴퍼니", body: "승인 5,000원", source: "카드"), now: noon)
    _ = try b.ingest(Notice(title: "스타벅스", body: "승인 5,000원", source: "토스"), now: noon)
    let a = b.rows[0]
    let other = b.rows[1]
    #expect(a.related(to: other) && a.duplicateReason(other).contains("비슷한"))
    let change = try b.useDuplicateName(other, prior: a)
    #expect(b.rows[0].merchant == "스타벅스" && b.rows[1].review == .duplicate)
    try b.undo(change)
    #expect(b.rows[0].merchant == a.merchant)
}
@Test func pastPurposeNeedsConfirmedEvidence() throws {
    var b = Ledger()
    let msg = Notice(body: "김민수에게 50,000원을 보냈어요", source: "토스")
    _ = try b.ingest(msg, now: day("2026-11-17T12:03:00"))
    _ = try b.ingest(msg, now: noon)
    #expect(b.previousPurpose(b.rows[1]) == nil)
    _ = try b.pickKind(.settlement, for: b.rows[0])
    _ = try b.confirm([b.rows[0]])
    #expect(b.previousPurpose(b.rows[1]) == .settlement)
}
@Test func budgetDoesNotAlterLedger() throws {
    var b = Ledger()
    b.prefs.budgets["2026-12"] = 310000
    for month in ["10", "11"] {
        var row = sample(.expense, 10000, date: day("2026-" + month + "-20T08:00:00"))
        row.fixed = true
        try b.put(row)
    }
    let estimate = try #require(BudgetPlan(b, month: noon, now: noon))
    #expect(estimate.days == 15 && estimate.daily == 20000 && estimate.reserved == 10000)
    #expect(b.list(noon, now: noon).isEmpty)
    try b.put(sample(.expense, 10000))
    #expect(BudgetPlan(b, month: noon, now: noon)?.reserved == 0)
    #expect(BudgetPlan(b, month: Seoul.offset(noon, -1), now: noon) == nil)
}
@Test func merchantFrequencyAndRefunds() throws {
    let a = sample(.expense, 10000, date: day("2026-11-12T12:00:00"))
    let b = sample(.expense, 20000)
    var r = sample(.refund, 2500)
    r.original = b.id
    let late = sample(.expense, 50000, date: day("2026-11-21T12:00:00"))
    let book = Ledger(rows: [a, b, r, late, sample(.expense, 5000)])
    let change = try #require(book.costChanges("식비", month: noon, filter: Filter(), now: noon).first)
    #expect(change.amount == 12500 && change.count == 2 && change.oldCount == 1 && change.refunds == 2500)
}
@Test func changingBillCanBeDismissedAndRestored() throws {
    var b = Ledger()
    for offset in -2...0 {
        var row = sample(
            .expense, Int64(100000 + offset * 500),
            date: Seoul.calendar.date(byAdding: .month, value: offset, to: noon)!)
        row.category = "주거·통신"
        row.merchant = "관리비"
        try b.put(row)
    }
    let suggestion = try #require(FlexibleBill.find(b, now: noon).first)
    let undo = try b.dismissBill(suggestion)
    #expect(FlexibleBill.find(b, now: noon).isEmpty && b.rows.allSatisfy { !$0.fixed })
    try b.undo(undo)
    #expect(FlexibleBill.find(b, now: noon).count == 1)
}

@Test func namedCandidateAndRetryFairness() throws {
    var b = Ledger()
    for n in 1...15 {
        _ = try b.ingest(Notice(body: "GS25에서 \(4200+n)원 결제"), now: noon)
    }
    var rotation = RetryRotation()
    let a = rotation.next(b.rows)
    let more = rotation.next(b.rows)
    #expect(a.count == 12 && more.count == 3)
    #expect(Set((a + more).map(\.id)).count == 15)
    let input = try #require(a.first)
    #expect(!input.context.contains("25") && input.names == ["GS25"])
    #expect(try !b.applyHint(ProposalHint(category: "장보기", nameIndex: 2), to: input))
    #expect(try b.applyHint(ProposalHint(category: "장보기", nameIndex: 1), to: input))
    #expect(b.item(input.id)?.category == "장보기" && b.item(input.id)?.merchant == "GS25")
}

@Test func genericGatewayAndDifferentTimeAreSafe() throws {
    var b = Ledger()
    _ = try b.ingest(Notice(title: "네이버페이", body: "카드 승인 10,000원"), now: noon)
    var row = b.rows[0]
    row.category = "육아·돌봄"
    #expect(row.correction == nil)
    let matrix = try SheetArchive(Ledger(rows: [sample(), sample(date: noon - 7200)])).matrix()
    let preview = try SheetImport(matrix, into: Ledger(), now: noon)
    #expect(preview.confirmedCount == 2)
}

@Test func questionMatchesBreakdown() {
    let old = day("2026-11-17T10:00:00")
    var prior = sample(.expense, 10000, date: old)
    prior.merchant = "배달의민족"
    var next = sample(.expense, 45000)
    next.merchant = "배민"
    var other = sample(.expense, 90000)
    other.excluded = true
    let b = Ledger(rows: [
        prior, sample(.expense, 10000, date: old), next, sample(.expense, 17000), other,
        sample(.expense, 80000, date: old + 86400),
    ])
    let report = CategoryChange(book: b, month: noon, now: noon, base: Filter(), category: "식비")
    #expect(CategoryChange.category(for: "식비가 왜 늘었지?") == "식비")
    #expect(report.delta == 42000 && report.current.days == 1 && report.previous.rows.count == 2)
    #expect(report.breakdown == "배달 35,000원 증가 · 나머지 7,000원 증가")
    #expect(
        report.delta == SpendingHighlight.candidates(b, month: noon, filter: Filter(), now: noon).first?.delta
    )
    #expect(CategoryChange(book: b, month: noon, now: noon, base: Filter(), category: "보험").delta == nil)
}

@Test func aliasSuggestionRequiresExistingRuleAndExplicitChoice() throws {
    var b = Ledger()
    _ = try b.ingest(Notice(title: "별가게", body: "카드 승인 5,000원"), now: noon)
    var row = b.inbox[0]
    row.category = "의료"
    _ = try b.revise(row, remember: true)
    _ = try b.confirm(b.inbox)
    _ = try b.ingest(Notice(title: "별가게수원점", body: "카드 승인 6,000원"), now: noon)
    let snapshot = b.inbox[0]
    let option = try #require(b.aliasOptions(snapshot).first)
    #expect(snapshot.category == "미분류")
    _ = try b.useSimilarCategory(option, for: snapshot)
    #expect(b.inbox[0].category == "의료" && b.inbox[0].merchant == "별가게수원점")
    #expect(throws: LedgerError.changed) { try b.useSimilarCategory(option, for: snapshot) }
}

@Test func regularBeforeFrequentPurchases() throws {
    var b = Ledger()
    for date in [noon, day("2026-11-17T12:03:00")] {
        var bill = sample(.expense, 9900, date: date - 1000)
        bill.merchant = "정기구독"
        try b.put(bill)
        try b.put(sample(date: date))
        try b.put(sample(date: date - 86400))
    }
    let matches = RecurringPayments(b.rows, now: noon).suggestions
    try #require(matches.count == 2)
    #expect(matches[0].pattern.contains("한 번씩"))
    #expect(matches[1].pattern.contains("여러 번"))
}

@Test func missingOCRPriceNeverInfersMoney() throws {
    let names = ["12월 16일", "10:15 봄식당 승인", "11:10 가을마트 승인 거절", "11:31 달빛점 승인", "8,500원"]
    let lines = names.enumerated().map {
        CaptureText(text: $0.element, x: 0.2, y: Double($0.offset) * 0.045, height: 0.025)
    }
    let candidates = CaptureParser.parse(
        lines, profile: .card, base: noon, page: 1, prefs: Preferences(), now: noon)
    try #require(candidates.count == 2)
    var book = Ledger()
    _ = try book.proposeCaptures(candidates)
    #expect(book.rows[0].merchant == "봄식당" && book.rows[0].amount == nil)
    #expect(book.rows[0].review == .amount && !book.rows[0].selectable)
    #expect(book.rows[1].value == 8500 && book.rows[1].merchant == "달빛점")
    #expect(Totals(book.rows).spend == 0)
}
