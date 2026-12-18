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
