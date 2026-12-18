import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

enum SyncFailure: String, Codable, LocalizedError {
    case auth = "기록은 저장됐어요. 기존 Google 계정으로 다시 연결해 주세요."
    case format = "시트의 거래 탭, 열 제목 또는 거래 ID가 달라 전송을 멈췄어요. 시트 변경 이력을 확인해 주세요."
    case offline = "이 기기에 저장됐어요. 연결이 복구되면 다시 시도해 주세요."
    case configuration = "Google 연결 설정이 필요해요. README의 iOS 클라이언트 설정을 확인해 주세요."
    case access = "시트 접근 권한과 Sheets API 설정을 확인해 주세요."
    var errorDescription: String? { rawValue }
}

struct SheetWrite {
    let line: Int
    let cells: [Any]
}

struct UploadPlan {
    static let columns = [
        "거래 일시", "유형", "금액", "사용처", "카테고리", "결제수단", "고정비", "통계 제외", "거래 ID", "작성자 ID", "원거래 ID", "버전", "삭제",
    ]
    var writes: [SheetWrite] = []
    var versions: [UUID: Int] = [:]

    init(ledger: Ledger, matrix: [[Any]]) throws {
        guard (matrix.first as? [String]) == Self.columns else { throw SyncFailure.format }
        let all = Dictionary(uniqueKeysWithValues: ledger.rows.map { ($0.id, $0) })
        var remote = [UUID: (Int, Int)]()
        for (offset, cells) in matrix.enumerated().dropFirst() {
            if cells.isEmpty { continue }
            guard cells.count == 13, let key = cells[8] as? String, let id = UUID(uuidString: key),
                let rev = cells[11] as? Int, let local = all[id], rev > 0,
                remote[id] == nil, rev >= local.sent && rev <= local.revision,
                (cells[9] as? String) == local.author.uuidString
            else { throw SyncFailure.format }
            if rev == local.revision && !(NSArray(array: cells).isEqual(to: Self.cells(local))) {
                throw SyncFailure.format
            }
            remote[id] = (offset + 1, rev)
        }
        var line = matrix.count + 1
        for row in ledger.rows {
            let location = remote[row.id]
            if location == nil && row.sent > 0 && row.confirmed && !row.shadow { throw SyncFailure.format }
            guard row.pending else { continue }
            if let (n, v) = location {
                if v < row.revision { writes.append(SheetWrite(line: n, cells: Self.cells(row))) }
            } else if row.confirmed && !row.shadow {
                guard line <= 50_000 else { throw SyncFailure.format }
                writes.append(SheetWrite(line: line, cells: Self.cells(row)))
                line += 1
            } else {
                // Negative receipt marks a local-only revision with no row on the server.
                versions[row.id] = -row.revision
                continue
            }
            versions[row.id] = row.revision
        }
    }
    static func cells(_ entry: Entry) -> [Any] {
        let common: [Any] = [
            entry.id.uuidString, entry.author.uuidString,
            entry.confirmed ? (entry.original?.uuidString ?? "") : "", entry.revision,
            !entry.confirmed || entry.shadow,
        ]
        guard entry.confirmed && !entry.shadow else { return Array(repeating: "", count: 8) + common }
        let first: [Any] = [
            ISO8601DateFormatter().string(from: entry.date), entry.kind.rawValue,
            entry.value, entry.merchant, entry.category, entry.method, entry.fixed, entry.excluded,
        ]
        return first + common
    }
}

extension Ledger {
    mutating func acknowledge(_ versions: [UUID: Int]) {
        for i in rows.indices {
            if let version = versions[rows[i].id], version <= rows[i].revision {
                if version < 0 {
                    rows[i].skipped = max(rows[i].skipped, -version)
                } else {
                    rows[i].sent = max(rows[i].sent, version)
                }
            }
        }
        prefs.lastSync = Date()
        prefs.failure = nil
    }
}

struct SheetsClient: Sendable {
    let token: String
    let session: URLSession
    init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    private func request(_ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: "https://sheets.googleapis.com/v4/spreadsheets" + path) else {
            throw SyncFailure.format
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: break
        case 401: throw SyncFailure.auth
        case 403, 404: throw SyncFailure.access
        case 429, 500...599, 0: throw SyncFailure.offline
        default: throw SyncFailure.format
        }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncFailure.format
        }
        return result
    }
    func create(account: String) async throws -> Destination {
        let header = UploadPlan.columns.map { ["userEnteredValue": ["stringValue": $0]] }
        let tab: [String: Any] = [
            "properties": [
                "title": "거래",
                "gridProperties": ["frozenRowCount": 1, "rowCount": 50_000, "columnCount": 13],
            ],
            "data": [["rowData": [["values": header]]]],
        ]
        let response = try await request(
            "", body: ["properties": ["title": "차곡 가계부", "timeZone": "Asia/Seoul"], "sheets": [tab]])
        guard let doc = response["spreadsheetId"] as? String,
            let sheets = response["sheets"] as? [[String: Any]],
            let props = sheets.first?["properties"] as? [String: Any],
            let id = props["sheetId"] as? Int
        else { throw SyncFailure.format }
        return Destination(account: account, document: doc, tab: id)
    }
    func upload(_ ledger: Ledger, to target: Destination) async throws -> [UUID: Int] {
        let root = "/" + target.document
        let meta = try await request(root + "?fields=sheets.properties")
        guard let sheets = meta["sheets"] as? [[String: Any]],
            sheets.contains(where: {
                let p = $0["properties"] as? [String: Any]
                return p?["sheetId"] as? Int == target.tab && p?["title"] as? String == "거래"
            })
        else { throw SyncFailure.format }
        let data = try await request(root + "/values/거래!A:M?valueRenderOption=UNFORMATTED_VALUE")
        let plan = try UploadPlan(ledger: ledger, matrix: data["values"] as? [[Any]] ?? [])
        for start in stride(from: 0, to: plan.writes.count, by: 400) {
            let writes: [[String: Any]] = plan.writes.dropFirst(start).prefix(400).map {
                ["range": "거래!A\($0.line):M\($0.line)", "values": [$0.cells]]
            }
            _ = try await request(
                root + "/values:batchUpdate", body: ["valueInputOption": "RAW", "data": writes])
        }
        return plan.versions
    }
}
