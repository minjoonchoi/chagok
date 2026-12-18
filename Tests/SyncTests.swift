import Foundation
import Testing

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
#if SWIFT_PACKAGE
    @testable import ChagokRules
#else
    @testable import Haru
#endif

@Test func lostResponseOfflineAndDelete() throws {
    var ledger = Ledger()
    for _ in 0..<3 { try ledger.put(sample()) }
    let blank: [[Any]] = [UploadPlan.columns]
    let encoded = try JSONEncoder().encode(ledger.rows)
    ledger.rows = try JSONDecoder().decode([Entry].self, from: encoded)
    let first = try UploadPlan(ledger: ledger, matrix: blank)
    #expect(first.writes.map(\.line) == [2, 3, 4])
    let saved = blank + first.writes.map(\.cells)
    let replay = try UploadPlan(ledger: ledger, matrix: saved)
    #expect(replay.writes.isEmpty)
    var edit = ledger.rows[0]
    edit.merchant = "=1+2"
    try ledger.put(edit)
    ledger.acknowledge(replay.versions)
    #expect(ledger.rows[0].pending)
    let second = try UploadPlan(ledger: ledger, matrix: saved)
    #expect(second.writes.count == 1 && second.writes[0].line == 2)
    var deleted = ledger.rows[0]
    deleted.deleted = true
    try ledger.put(deleted)
    let third = try UploadPlan(ledger: ledger, matrix: saved)
    let tombstone = try #require(third.writes.first)
    #expect(tombstone.line == 2 && tombstone.cells.last as? Bool == true)
    #expect(tombstone.cells.prefix(8).allSatisfy { $0 as? String == "" })
    ledger.acknowledge(third.versions)
    #expect(ledger.rows.filter(\.pending).isEmpty)
}
@Test func rejectConflict() throws {
    var book = Ledger()
    try book.put(sample())
    let row = UploadPlan.cells(book.rows[0])
    #expect(throws: SyncFailure.format) { _ = try UploadPlan(ledger: book, matrix: [["잘못된 헤더"]]) }
    #expect(throws: SyncFailure.format) {
        _ = try UploadPlan(ledger: book, matrix: [UploadPlan.columns, row, row])
    }
    var newer = row
    newer[11] = 8
    #expect(throws: SyncFailure.format) {
        _ = try UploadPlan(ledger: book, matrix: [UploadPlan.columns, newer])
    }
}

private final class Stub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let valid = request.value(forHTTPHeaderField: "Authorization") == "Bearer test"
        var result: [String: Any] = [:]
        var code = valid ? 200 : 401
        if url.path.hasSuffix("spreadsheets") {
            result = ["spreadsheetId": "testDoc", "sheets": [["properties": ["sheetId": 100]]]]
        } else if url.path.contains("batchUpdate") {
            let data = request.httpBody ?? Data()
            if !data.isEmpty {
                let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                if payload?["valueInputOption"] as? String != "RAW" { code = 400 }
            }
        } else if url.path.contains("/values/") {
            result = ["values": [UploadPlan.columns]]
        } else {
            result = ["sheets": [["properties": ["sheetId": 100, "title": "거래"]]]]
        }
        let reply = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: result))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
@Test func requestAndAuth() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Stub.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    var book = Ledger()
    try book.put(sample())
    let api = SheetsClient(token: "test", session: session)
    let dest = try await api.create(account: "test")
    let result = try await api.upload(book, to: dest)
    #expect(result[book.rows[0].id] == 1)
    do {
        _ = try await SheetsClient(token: "expired", session: session).upload(book, to: dest)
        Issue.record("Expired token accepted")
    } catch { #expect(error as? SyncFailure == .auth) }
}
@Test func deletedWhileWriteWasLost() throws {
    var book = Ledger()
    try book.put(sample())
    let initial = try UploadPlan(ledger: book, matrix: [UploadPlan.columns])
    var row = book.rows[0]
    row.deleted = true
    let undo = try book.edit(row)
    let missing = try UploadPlan(ledger: book, matrix: [UploadPlan.columns])
    #expect(missing.writes.isEmpty)
    let before = [UploadPlan.columns, initial.writes[0].cells] as [[Any]]
    let retried = try UploadPlan(ledger: book, matrix: before)
    #expect(retried.writes[0].line == 2 && retried.writes[0].cells[12] as? Bool == true)
    book.acknowledge(retried.versions)
    try book.undo(undo)
    let restored = try UploadPlan(ledger: book, matrix: [UploadPlan.columns, retried.writes[0].cells])
    #expect(restored.writes[0].line == 2 && restored.writes[0].cells[2] as? Int64 == 12500)
}
@Test func sheetNeverContainsMemo() throws {
    var book = Ledger()
    var row = sample()
    row.merchant = "=SUM(1,1)"
    row.memo = "개인 기록"
    try book.put(row)
    let outbound = try UploadPlan(ledger: book, matrix: [UploadPlan.columns])
    let cells = outbound.writes[0].cells
    #expect(cells[3] as? String == row.merchant)
    #expect(!cells.compactMap { $0 as? String }.contains(row.memo))
    let matrix = [UploadPlan.columns, cells] as [[Any]]
    let value = try JSONSerialization.data(withJSONObject: matrix)
    let echoed = try #require(try JSONSerialization.jsonObject(with: value) as? [[Any]])
    let replay = try UploadPlan(ledger: book, matrix: echoed)
    #expect(replay.writes.isEmpty)
}
