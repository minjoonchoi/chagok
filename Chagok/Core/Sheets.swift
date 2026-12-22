import Foundation

enum TransferError: Error, Equatable, LocalizedError {
    case configuration, auth, access, read, write, invalidLink, invalidSheet
    case row(Int)
    case limit, changed, empty
    var errorDescription: String? {
        switch self {
        case .configuration: return "이 앱에서 Google 로그인을 아직 사용할 수 없어요. iPhone에 저장된 내역은 그대로예요."
        case .auth: return "로그인과 시트 접근 권한을 확인해 주세요. iPhone에 저장한 내역은 그대로예요."
        case .access: return "문서를 열 수 없어요. 차곡에서 내보낸 계정과 링크를 확인해 주세요."
        case .read: return "시트를 읽지 못했어요. 인터넷 연결과 ‘거래’ 탭을 확인해 주세요."
        case .write: return "시트가 만들어졌는지 확인하지 못했어요. 다시 내보내기 전에 Google 드라이브에 새 시트가 있는지 확인해 주세요."
        case .invalidLink: return "차곡에서 내보낸 Google 시트의 링크나 문서 ID를 입력해 주세요."
        case .invalidSheet: return "‘거래’ 탭의 열 제목과 순서를 확인해 주세요. 가져온 거래가 없어요."
        case .row(let n): return "거래 탭 \(n)행의 값, ID 또는 환불 연결을 확인해 주세요. iPhone에 저장한 내역은 그대로예요."
        case .limit: return "한 번에 거래 49,999건까지 처리할 수 있어요."
        case .changed: return "미리보기 이후 장부가 바뀌었어요. 다시 미리보기를 열어 주세요."
        case .empty: return "내보낼 거래가 없어요. 거래 제안을 먼저 확정해 주세요."
        }
    }
}

// Typed literal cells. Never interpret text beginning with '=' as a formula.
enum SheetCell: Equatable, Sendable {
    case text(String)
    case number(Int64)
    case flag(Bool)
    var string: String? {
        if case .text(let v) = self { return v }
        return nil
    }
    var int: Int64? {
        if case .number(let v) = self { return v }
        return nil
    }
    var bool: Bool? {
        if case .flag(let v) = self { return v }
        return nil
    }
}

struct SheetArchive: Sendable {
    static let columns = [
        "거래 일시", "유형", "금액", "사용처", "카테고리", "결제수단", "고정비", "통계 제외", "거래 ID", "작성자 ID", "원거래 ID", "버전", "삭제",
    ]
    static let header = columns.map(SheetCell.text)
    static let limit = 49_999
    let rows: [Entry]
    init(_ book: Ledger) {
        rows = book.rows.filter { $0.confirmed && !$0.shadow }.sorted { $0.date < $1.date }
    }
    func matrix() throws -> [[SheetCell]] {
        guard !rows.isEmpty else { throw TransferError.empty }
        guard rows.count <= Self.limit else { throw TransferError.limit }
        let clock = ISO8601DateFormatter()
        return [Self.header]
            + rows.map { row -> [SheetCell] in
                [
                    .text(clock.string(from: row.date)), .text(row.kind.rawValue), .number(row.value),
                    .text(Parser.safe(row.merchant)), .text(row.category), .text(Parser.safe(row.method)),
                    .flag(row.fixed), .flag(row.excluded), .text(row.id.uuidString),
                    .text(row.author.uuidString),
                    .text(row.original?.uuidString ?? ""), .number(Int64(row.revision)), .flag(false),
                ]
            }
    }
    static func documentID(_ input: String) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = { (s: String) in s.wholeMatch(of: #/[A-Za-z0-9_-]{10,200}/#) != nil }
        if valid(text) { return text }
        guard let u = URLComponents(string: text), u.scheme == "https", u.host == "docs.google.com",
            u.user == nil, u.password == nil, u.port == nil,
            let match = u.percentEncodedPath.wholeMatch(
                of: #//spreadsheets/(?:u/[0-9]+/)?d/([A-Za-z0-9_-]{10,200})(?:/.*)?/#)
        else { throw TransferError.invalidLink }
        return String(match.1)
    }
}

// The preview is a local snapshot. The final commit needs neither OAuth nor a second network read.
struct SheetImport: Sendable {
    let additions: [Entry]
    let skipped: Int
    private let before: [Entry]
    var reviewCount: Int { additions.filter { !$0.confirmed }.count }
    var confirmedCount: Int { additions.count - reviewCount }

    init(_ matrix: [[SheetCell]], into book: Ledger, now: Date = Date()) throws {
        guard matrix.first == SheetArchive.header else { throw TransferError.invalidSheet }
        guard matrix.count <= SheetArchive.limit + 1 else { throw TransferError.limit }
        before = book.rows
        let clock = ISO8601DateFormatter()
        var seen = Set<UUID>()
        var known = Dictionary(uniqueKeysWithValues: book.rows.map { ($0.id, $0) })
        var ignored = 0
        var parsed: [(Int, Entry)] = []
        for (index, cells) in matrix.enumerated().dropFirst() {
            if cells.allSatisfy({ $0 == .text("") }) { continue }
            let n = index + 1
            guard cells.count == 13, let id = UUID(uuidString: cells[8].string ?? ""),
                seen.insert(id).inserted,
                let deleted = cells[12].bool
            else { throw TransferError.row(n) }
            // Legacy tombstones and existing IDs (including local deletions) never change the device.
            if deleted || known[id] != nil {
                ignored += 1
                continue
            }
            guard let stamp = cells[0].string, let date = clock.date(from: stamp),
                clock.string(from: date) == stamp,
                let kind = Kind(rawValue: cells[1].string ?? ""), let amount = cells[2].int, amount > 0,
                amount <= .limit,
                let merchant = cells[3].string, let category = cells[4].string, categories.contains(category),
                let method = cells[5].string, let fixed = cells[6].bool, let excluded = cells[7].bool,
                let author = UUID(uuidString: cells[9].string ?? ""), let base = cells[10].string,
                let version = cells[11].int, version > 0, version <= Int32.max,
                kind == .refund ? UUID(uuidString: base) != nil : base.isEmpty
            else { throw TransferError.row(n) }
            let entry = Entry(
                id: id, author: author, date: date, received: now, kind: kind, amount: amount,
                merchant: Parser.safe(merchant), category: category, method: Parser.safe(method),
                source: "Google 시트",
                original: UUID(uuidString: base), fixed: fixed, excluded: excluded, revision: Int(version))
            parsed.append((n, entry))
        }
        // A sheet may be sorted newest first. Always validate the parent before a refund.
        var local = Dictionary(
            grouping: book.rows.filter { !$0.deleted && !$0.shadow && $0.review != .duplicate },
            by: { $0.value })
        var available = [UUID: Int64]()
        for row in book.rows where row.confirmed && row.kind == .expense { available[row.id] = row.value }
        for row in book.rows where row.confirmed && row.kind == .refund {
            if let id = row.original { available[id, default: 0] -= row.value }
        }
        var result = [Entry]()
        for (n, var row) in parsed.filter({ $0.1.kind != .refund }) + parsed.filter({ $0.1.kind == .refund })
        {
            if let id = row.original {
                guard let parent = known[id], !parent.deleted, parent.kind == .expense,
                    parent.date <= row.date,
                    let balance = available[id], row.value <= balance
                else { throw TransferError.row(n) }
                row.category = parent.category
                row.merchant = parent.merchant
                row.fixed = parent.fixed
                row.excluded = parent.excluded
                if !parent.confirmed {
                    row.original = nil
                    row.review = .refund
                    row.proposal = Proposal()
                }
            }
            if row.review == .ready,
                let match = local[row.value]?.first(where: {
                    Ledger.possibleDuplicate(row, $0) || ($0.dayOnly && Ledger.overlap(row, $0))
                })
            {
                row.review = .duplicate
                row.duplicateOf = match.id
                row.proposal = Proposal()
            }
            if row.kind == .expense { available[row.id] = row.value }
            if let id = row.original, row.confirmed { available[id, default: 0] -= row.value }
            known[row.id] = row
            if row.review != .duplicate { local[row.value, default: []].append(row) }
            result.append(row)
        }
        additions = result
        skipped = ignored
    }
    func apply(to book: inout Ledger) throws {
        guard book.rows == before else { throw TransferError.changed }
        book.rows.append(contentsOf: additions)
    }
}
