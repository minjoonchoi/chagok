import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

@Test func namesAndPrompts() throws {
    for provider in ShortcutSource.allCases where provider.isNamed {
        let prompt = try #require(provider.instruction)
        #expect(provider.shortcutName == "차곡 " + provider.rawValue + " 기록")
        #expect(prompt.contains("‘차곡’의 ‘금융 알림 기록’"))
        #expect(prompt.contains(provider.rawValue))
        #expect(prompt.contains(ShortcutSource.action))
        #expect(prompt.contains("본문") && prompt.contains("제목") && prompt.contains("출처"))
        #expect(!prompt.contains("http"))
        let parts = URLComponents(url: provider.edit, resolvingAgainstBaseURL: false)
        #expect(parts?.queryItems?.first?.value == provider.shortcutName)
    }
    #expect(ShortcutSource.sms.instruction == nil && ShortcutSource.other.instruction == nil)
}
@Test func templateValidation() {
    let id = String(repeating: "a", count: 32)
    let good = "https://www.icloud.com/shortcuts/" + id
    for url in [
        good + "?redirect=test", good + "/",
        good.replacingOccurrences(of: "icloud.com", with: "icloud.com.test"), "shortcuts://run-shortcut",
        good + "a",
    ] {
        #expect(ShortcutSource.toss.importPage(["토스": url]) == nil)
    }
    #expect(ShortcutSource.toss.importPage(["토스": good])?.absoluteString == good)
}
@Test func actualResultsOnly() throws {
    var book = Ledger()
    let attempt = SetupAttempt(method: .description, started: noon)
    func progress() -> SetupProgress { SetupProgress(source: .toss, attempt: attempt, prefs: book.prefs) }
    _ = try book.receive(Notice(body: "봄식당 12,500원 결제", source: "토스"), now: noon - 10)
    #expect(progress().latest == nil)
    _ = try book.receive(Notice(body: "마트 5,000원 결제", source: "카카오뱅크"), now: noon + 1)
    #expect(progress().latest == nil)
    _ = try book.receive(Notice(source: "토스"), now: noon + 2)
    #expect(progress().latest?.outcome == .empty && book.rows.count == 2)
    _ = try book.receive(Notice(body: "카드 승인 13,000원", source: "토스"), now: noon + 3)
    #expect(progress().latest?.outcome == .needsTitle)
    _ = try book.receive(Notice(body: "가을마트 7,000원 승인", source: "토스"), now: noon + 4)
    #expect(progress().match?.outcome == .recorded)
    _ = try book.receive(Notice(body: "인증번호 123456", source: "토스"), now: noon + 5)
    #expect(progress().latest?.lastRecorded == noon + 4)
    #expect(progress().latest?.outcome == .ignored)
    let bytes = try JSONEncoder().encode(book.prefs)
    #expect(!String(decoding: bytes, as: UTF8.self).contains("123456"))
    #expect(!String(decoding: bytes, as: UTF8.self).contains("가을마트"))
}
@Test func unattributedInputAndMigration() throws {
    var book = Ledger()
    book.prefs = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(book.prefs))
    _ = try book.receive(Notice(body: "봄식당 12,500원 결제"), now: noon)
    let p = SetupProgress(
        source: .toss, attempt: SetupAttempt(method: .manual, started: noon - 1), prefs: book.prefs)
    #expect(p.unidentified?.outcome == .recorded && p.match == nil)
    #expect(book.rows.count == 1 && book.rows[0].merchant == "봄식당")
}

@Test func existingShortcutKeepsItsOriginalEditLink() throws {
    let legacy = try JSONDecoder().decode(
        SetupAttempt.self, from: Data(#"{"method":"description","started":0}"#.utf8))
    let current = SetupAttempt(
        method: .description, started: noon, createdName: ShortcutSource.toss.shortcutName)
    let priorLink = URLComponents(url: legacy.editURL(for: .toss), resolvingAgainstBaseURL: false)
    #expect(priorLink?.queryItems?.first?.value == "하루 토스 기록")
    #expect(current.editURL(for: .toss) == ShortcutSource.toss.edit)
}

@Test func sourceSpecificSetupExplainsAutomaticInput() {
    for source in ShortcutSource.allCases where source.isNamed {
        let fields = Dictionary(uniqueKeysWithValues: source.fields)
        #expect(fields["출처"] == source.rawValue)
        #expect(fields["본문"] == "알림 → 본문" && fields["제목"] == "알림 → 제목")
        #expect(source.instruction?.contains("실행 전 확인") == true)
        #expect(source.instruction?.contains("제공될 때만") == true)
    }
    #expect(ShortcutSource.sms.fields.map(\.value) == ["메시지 → 콘텐츠", "거래 문자"])
}

@Test func savedReviewRepeatedAndEmptyAreDistinct() throws {
    var ledger = Ledger()
    var first = card
    first.source = "토스"
    first.eventKey = "test-key"
    _ = try ledger.receive(first, now: noon)
    _ = try ledger.receive(first, now: noon + 1)
    #expect(ledger.prefs.receipts?["토스"]?.lastRecorded == noon)
    #expect(ledger.prefs.receipts?["토스"]?.lastDuplicate == noon + 1)
    first.eventKey = nil
    _ = try ledger.receive(first, now: noon + 2)
    _ = try ledger.receive(Notice(body: "김민수 송금 50,000원", source: "토스"), now: noon + 3)
    _ = try ledger.receive(Notice(body: "인증번호 982301", source: "토스"), now: noon + 4)
    _ = try ledger.receive(Notice(source: "토스"), now: noon + 5)
    let receipt = try #require(ledger.prefs.receipts?["토스"])
    #expect(receipt.lastRecorded == noon + 3 && receipt.lastInput == noon + 4)
    #expect(receipt.lastDuplicate == noon + 2 && receipt.time == noon + 5)
    let log = receipt.recent(at: noon + 5)
    #expect(log.map(\.outcome) == [.recorded, .repeated, .duplicate, .review, .ignored, .empty])
    #expect(log.filter(\.stored).count == ledger.rows.count && ledger.inbox.count == 3)
    #expect(ledger.list(noon).isEmpty && SheetArchive(ledger).rows.isEmpty)
    let json = String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
    for privateValue in ["김민수", "봄식당", "test-key", "982301", "12,500"] {
        #expect(!json.contains(privateValue))
    }
}

@Test func activityExpiresAndStaysPerSource() throws {
    var ledger = Ledger()
    _ = try ledger.receive(Notice(body: "카드 승인 12,500원", source: "토스"), now: noon)
    _ = try ledger.receive(Notice(body: "카드 승인 8,500원", source: "거래 문자"), now: noon + 1)
    _ = try ledger.receive(Notice(body: "승인 8,500원 5,200원", source: "토스"), now: noon + 2)
    _ = try ledger.receive(Notice(source: "단축어"), now: noon + 3)
    let tracker = SetupProgress(
        source: .toss, attempt: SetupAttempt(method: .manual, started: noon - 1), prefs: ledger.prefs)
    let receipt = try #require(tracker.latest)
    #expect(receipt.outcome == .amount && receipt.lastRecorded == noon + 2)
    #expect(receipt.recent(at: noon + 86399).map(\.outcome) == [.needsTitle, .amount])
    #expect(receipt.recent(at: noon + 86400).count == 1)
    #expect(receipt.recent(at: noon + 86402).isEmpty)
    #expect(ledger.prefs.receipts?["거래 문자"]?.lastRecorded == noon + 1)
    _ = try ledger.receive(Notice(source: "토스"), now: noon + 86403)
    #expect(ledger.prefs.receipts?["토스"]?.activity?.count == 1)
}

@Test func oldReceiptsDecodeWithoutInventingCounts() throws {
    let json = #"{"time":0,"outcome":"recorded","bodyPresent":true,"titlePresent":true,"lastRecorded":0}"#
    let old = try JSONDecoder().decode(ShortcutReceipt.self, from: Data(json.utf8))
    #expect(old.lastRecorded == old.time && old.activity == nil && old.lastDuplicate == nil)
    var ledger = Ledger()
    ledger.prefs.receipts = ["토스": old]
    _ = try ledger.receive(Notice(source: "토스"), now: noon)
    #expect(ledger.prefs.receipts?["토스"]?.lastRecorded == old.time)
}

@Test func deliveryScopePreservesMidnightAndDateOnlyMatches() throws {
    let midnight = day("2026-12-17T00:00:00")
    for time in [midnight, noon, midnight + 86399] {
        var payment = card
        payment.time = time
        let delivery = ShortcutDelivery(payment, prefs: Preferences(), now: noon)
        guard case .window(let interval) = delivery.scope(in: Preferences()) else {
            Issue.record("Missing bounded search")
            return
        }
        #expect(interval.start <= time - 180 && interval.end >= time + 180)
        #expect(interval.start <= midnight && interval.end >= midnight + 86399)
        #expect(interval.duration <= 86580)
        var capture = sample(date: midnight)
        capture.estimated = true
        capture.source = "은행 캡처"
        let unrelated = (1...5000).map { sample(date: midnight - Double($0 * 86400)) }
        let history = Ledger(rows: unrelated + [capture])
        var full = history
        var window = Ledger(rows: history.rows.filter { interval.contains($0.date) }, prefs: history.prefs)
        #expect(window.rows.count == 1)
        _ = try full.receive(delivery)
        _ = try window.receive(delivery)
        #expect(full.rows.last == window.rows.last && full.prefs == window.prefs)
        #expect(window.rows.last?.duplicateOf == capture.id)
    }
}

@Test func deliveryAvoidsRowsForNoiseAndPreservesRefundHistory() throws {
    let prefs = Preferences()
    for text in ["", "인증번호 111111", "광고 1,000원", "승인 거절"] {
        #expect(
            ShortcutDelivery(Notice(body: text), prefs: prefs, now: noon).scope(in: prefs) == .settingsOnly)
    }
    let cancel = Notice(title: "봄식당", body: "부분 취소 2,500원", time: noon)
    let delivery = ShortcutDelivery(cancel, prefs: prefs, now: noon)
    #expect(delivery.scope(in: prefs) == .all)
    let original = sample(date: noon - 86400 * 90)
    var ledger = Ledger(rows: [original], prefs: prefs)
    _ = try ledger.receive(delivery)
    #expect(ledger.rows.last?.original == original.id)
}

@Test func sharedShortcutHasNoFixedOriginAndSummarizesOnlyObservedPushes() throws {
    let fields = Dictionary(uniqueKeysWithValues: ShortcutSource.multiple.fields.map { ($0.name, $0.value) })
    #expect(fields["본문"] == "알림 → 본문" && fields["제목"] == "알림 → 제목")
    #expect(fields["출처"]?.contains("빈칸") == true)
    #expect(ShortcutSource.multiple.instruction == nil)
    var book = Ledger()
    let start = SetupAttempt(method: .manual, started: noon)
    func status() -> SetupProgress { SetupProgress(source: .multiple, attempt: start, prefs: book.prefs) }
    _ = try book.receive(Notice(body: "어제카페 900원 승인", source: "토스"), now: noon - 10)
    _ = try book.receive(Notice(body: "문자상점 800원 승인", source: "거래 문자"), now: noon + 1)
    #expect(status().latest == nil)
    _ = try book.receive(Notice(body: "봄식당 1200원 승인", source: "토스"), now: noon + 2)
    _ = try book.receive(Notice(body: "오늘카페 8000원 승인", source: "현대카드"), now: noon + 3)
    #expect(status().latestOrigin == "현대카드")
    _ = try book.receive(Notice(body: "인증번호 123456"), now: noon + 4)
    let latest = try #require(status().latest)
    #expect(status().latestOrigin == nil && latest.outcome == .ignored)
    #expect(latest.lastRecorded == noon + 3 && latest.recent(at: noon + 5).count == 3)
    #expect(latest.recent(at: noon + 5).filter(\.stored).count == 2)
    #expect(Totals(book.rows).spend == 0)
}

@Test func delayedDeliveryCannotEraseNewerActivity() throws {
    var book = Ledger()
    _ = try book.receive(Notice(body: "봄식당 결제 5000원"), now: noon + 2)
    _ = try book.receive(Notice(body: "가맹점 달빛점 7000원"), now: noon)
    let receipt = try #require(book.prefs.receipts?["unattributed"])
    #expect(receipt.time == noon + 2 && receipt.lastRecorded == noon + 2)
    #expect(receipt.recent(at: noon + 3).count == 2 && book.inbox.count == 2)
}

@Test func sharedShortcutWithoutAppNameFlagsPossibleOverlapButDoesNotMerge() throws {
    var book = Ledger()
    _ = try book.receive(Notice(title: "봄식당", body: "카드 승인 12500원"), now: noon)
    _ = try book.receive(Notice(title: "다른식당", body: "결제 12500원"), now: noon + 60)
    #expect(book.rows.count == 2 && book.rows.last?.review == .duplicate)
    #expect(book.rows.last?.duplicateOf == book.rows.first?.id)
    #expect(book.rows.allSatisfy { !$0.confirmed && !$0.deleted })
}

@Test func extraNoticeFormatsAreRedactedAndFailToReview() throws {
    var notice = Notice(title: "체크카드", body: "달빛상점 12:30 6,500원 잔액 530,000원")
    let input = try #require(Parser.screeningInput(notice, now: noon))
    #expect(input.amounts == [6500] && input.context.contains("[금액1]"))
    #expect(!input.context.contains("530") && !input.context.contains("6,500"))
    let answers: [ProposalHint?] = [nil, ProposalHint(), ProposalHint(amountIndex: 1, informationOnly: true)]
    for hint in answers {
        var book = Ledger()
        notice.screen(with: hint)
        _ = try book.receive(notice, now: noon)
        let draft = try #require(book.inbox.first)
        #expect(draft.needsKindChoice && !draft.selectable && draft.amount == 6500)
    }
    notice.screen(with: ProposalHint(informationOnly: true))
    var book = Ledger()
    _ = try book.receive(notice, now: noon)
    #expect(book.rows.isEmpty && book.prefs.receipts?["unattributed"]?.outcome == .ignored)
    var strong = card
    strong.screen(with: ProposalHint(informationOnly: true))
    #expect(Parser.screeningInput(strong, now: noon) == nil)
    _ = try book.receive(strong, now: noon + 1)
    #expect(book.inbox.count == 1 && book.inbox.first?.amount == 12500)
}

@Test func screeningSkipsOffersAndSummariesBeforeInference() throws {
    for text in [
        "지금 결제하면 5,000원 할인", "이번 달 카드 이용금액 850,000원", "결제 예정 금액 120,000원",
        "가맹점 12:30 인증번호 111222 1,000원", "카드 승인 요청 2,000원", "쿠폰으로 5,000원 받으세요",
        "이번 달 결제 합계 340,000원", "5,000원 결제 거절", "카드 12:30 잔액 12,000원",
    ] {
        let notice = Notice(body: text)
        #expect(Parser.screeningInput(notice, now: noon) == nil)
        #expect(Parser.parse(notice, prefs: Preferences(), now: noon) == nil)
    }
}
