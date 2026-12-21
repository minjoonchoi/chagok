import Foundation
import PDFKit
import UIKit

enum StatementFile {
    static func read(_ url: URL, base: Date, prefs: Preferences) async throws -> Statement {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let bytes = try file.read(upToCount: 5_000_001), bytes.count <= 5_000_000 else {
            throw StatementIssue.size
        }
        guard url.pathExtension.lowercased() == "pdf" else { return try Statement.csv(bytes, prefs: prefs) }
        guard let doc = PDFDocument(data: bytes) else { throw StatementIssue.invalid }
        guard !doc.isLocked else { throw StatementIssue.locked }
        guard doc.pageCount <= 10 else { throw StatementIssue.size }
        var statement = Statement()
        for index in 0..<doc.pageCount {
            try Task.checkCancellation()
            let image: Data? = autoreleasepool {
                doc.page(at: index)?.thumbnail(of: CGSize(width: 2100, height: 3000), for: .cropBox).pngData()
            }
            guard let image else {
                statement.skipped += 1
                continue
            }
            let entries = try await VisionReader.scan(
                image, profile: .card, base: base, page: index + 1, prefs: prefs)
            if entries.isEmpty { statement.skipped += 1 }
            for var candidate in entries {
                candidate.row.source = "카드 명세서 PDF"
                statement.rows.append(candidate)
            }
            guard statement.rows.count <= 500 else { throw StatementIssue.size }
        }
        guard !statement.rows.isEmpty else { throw StatementIssue.empty }
        return statement
    }
}
