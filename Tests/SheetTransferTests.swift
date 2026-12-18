import Foundation
import Testing

#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

@Test func onlyConfirmedPublicColumnsLeaveTheDevice() throws {
    var b = Ledger()
    var entry = sample()
    entry.memo = "기기 전용 비밀"
    entry.merchant = "=SUM(1,2)"
    entry.method = "카드 1234567890"
    try b.put(entry)
    _ = try b.receive(card)
    var removed = sample()
    removed.deleted = true
    try b.put(removed)
    let copy = try SheetArchive(b).matrix()
    #expect(copy.count == 2 && copy[1].count == 13)
    #expect(copy[1][3] == .text("=SUM(1,2)"))
    #expect(!copy[1].contains(.text(entry.memo)))
    #expect(!copy[1].contains(.text(entry.method)))
    #expect(throws: TransferError.empty) { try SheetArchive(Ledger()).matrix() }
}
@Test func importPreviewAndReimportAreLocal() throws {
    var source = Ledger()
    var entry = sample()
    entry.fixed = true
    entry.excluded = true
    entry.method = "체크"
    entry.category = "카페"
    try source.put(entry)
    try source.put(sample(.income, 120000))
    let matrix = try SheetArchive(source).matrix()
    var target = Ledger()
    target.prefs.budgets["2026-12"] = 92000
    let original = target
    let preview = try SheetImport(matrix, into: target)
    #expect(target == original && preview.confirmedCount == 2 && preview.skipped == 0)
    try preview.apply(to: &target)
    #expect(target.prefs == original.prefs && target.rows.count == 2)
    #expect(target.item(entry.id)?.author == source.prefs.author)
    #expect(target.item(entry.id)?.fixed == true && target.item(entry.id)?.excluded == true)
    #expect(Totals(target.rows).income == 120000 && Totals(target.rows).spend == 0)
    let repeatPlan = try SheetImport(matrix, into: target)
    #expect(repeatPlan.additions.isEmpty && repeatPlan.skipped == 2)
    #expect(throws: TransferError.changed) { try preview.apply(to: &target) }
}
@Test func importProtectsLocalEditsDeletesAndLaterArrivals() throws {
    var b = Ledger()
    try b.put(sample())
    let snapshot = try SheetArchive(b).matrix()
    var edit = b.rows[0]
    edit.amount = 5600
    try b.put(edit)
    let preserved = try SheetImport(snapshot, into: b)
    #expect(preserved.additions.isEmpty && b.rows[0].amount == 5600)
    edit = b.rows[0]
    edit.deleted = true
    try b.put(edit)
    #expect(try SheetImport(snapshot, into: b).skipped == 1)
    var target = Ledger()
    let preview = try SheetImport(snapshot, into: target)
    _ = try target.receive(card)
    let before = target
    #expect(throws: TransferError.changed) { try preview.apply(to: &target) }
    #expect(target == before)
}
@Test func importedDuplicatesGoToReviewWithoutDoubleCounting() throws {
    var b = Ledger()
    try b.put(sample())
    let incoming = try SheetArchive(Ledger(rows: [sample()])).matrix()
    let preview = try SheetImport(incoming, into: b)
    #expect(preview.confirmedCount == 0 && preview.reviewCount == 1)
    try preview.apply(to: &b)
    #expect(b.questions.first?.duplicateOf == b.rows[0].id && Totals(b.rows).spend == 12500)
    #expect(try SheetImport(incoming, into: b).skipped == 1)
}
@Test func validateRefundsRegardlessOfSheetSorting() throws {
    var b = Ledger()
    try b.put(sample())
    var refund = sample(.refund, 2500, date: noon + 86400)
    refund.original = b.rows[0].id
    try b.put(refund)
    var data = try SheetArchive(b).matrix()
    data.swapAt(1, 2)
    let preview = try SheetImport(data, into: Ledger())
    #expect(Totals(preview.additions).spend == 10000)
    #expect(preview.additions.last?.original == b.rows[0].id)
    var extra = data[1]
    extra[8] = .text(UUID().uuidString)
    extra[2] = .number(11000)
    data.append(extra)
    #expect(throws: TransferError.row(4)) { try SheetImport(data, into: Ledger()) }
    #expect(throws: TransferError.row(2)) { try SheetImport(Array(data.prefix(2)), into: Ledger()) }
}
@Test func malformedSheetsAreRejectedBeforeAnyWrite() throws {
    let book = Ledger(rows: [sample()])
    let data = try SheetArchive(book).matrix()
    #expect(throws: TransferError.invalidSheet) { try SheetImport([[.text("다른 형식")]], into: book) }
    #expect(throws: TransferError.row(3)) { try SheetImport(data + [data[1]], into: Ledger()) }
    let invalid: [(Int, SheetCell)] = [
        (0, .text("2026-02-31T00:00:00Z")), (1, .text("XX")), (2, .number(0)), (2, .number(Int64.limit + 1)),
        (2, .text("10000")), (4, .text("가짜")), (7, .number(1)), (8, .text("ID")), (9, .text("작성자")),
        (10, .text("원거래")), (11, .number(-1)), (12, .text("false")),
    ]
    for (pos, value) in invalid {
        var broken = data
        broken[1][pos] = value
        #expect(throws: TransferError.row(2)) { try SheetImport(broken, into: Ledger()) }
    }
}
@Test func legacySheetTombstonesDoNotDeleteRows() throws {
    let b = Ledger(rows: [sample()])
    var matrix = try SheetArchive(b).matrix()
    for i in 0..<8 { matrix[1][i] = .text("") }
    matrix[1][12] = .flag(true)
    var existing = b
    let plan = try SheetImport(matrix, into: b)
    try plan.apply(to: &existing)
    #expect(plan.skipped == 1 && existing == b)
    #expect(try SheetImport(matrix, into: Ledger()).additions.isEmpty)
}
@Test func documentLinksAreParsedLocally() throws {
    let key = "abcdefgh-1234567_ZZ"
    for link in [
        key, "https://docs.google.com/spreadsheets/d/\(key)/edit?gid=0",
        "https://docs.google.com/spreadsheets/u/0/d/\(key)/edit#gid=123",
    ] {
        #expect(try SheetArchive.documentID(link) == key)
    }
    for bad in [
        "", "https://other.org/spreadsheets/d/\(key)",
        "https://docs.google.com@evil.example/spreadsheets/d/\(key)",
        "https://docs.google.com/spreadsheets/d/\(key)%2Fbad",
        "https://docs.google.com/spreadsheets/d/abc/edit",
    ] {
        #expect(throws: TransferError.invalidLink) { try SheetArchive.documentID(bad) }
    }
}
@Test func obsoleteSyncFieldsAreIgnoredOnUpgrade() throws {
    var b = Ledger()
    try b.put(sample())
    var raw = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(b.rows[0])) as? [String: Any])
    raw["sent"] = 7
    raw["skipped"] = 1
    let restored = try JSONDecoder().decode(Entry.self, from: JSONSerialization.data(withJSONObject: raw))
    #expect(restored == b.rows[0])
    var settings = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(b.prefs)) as? [String: Any])
    settings["destination"] = ["account": "test", "document": "example", "tab": 1]
    settings["failure"] = "old offline warning"
    let prefs = try JSONDecoder().decode(
        Preferences.self, from: JSONSerialization.data(withJSONObject: settings))
    #expect(prefs == b.prefs)
}
