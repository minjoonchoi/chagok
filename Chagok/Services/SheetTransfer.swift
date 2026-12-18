import GoogleAPIClientForREST_Sheets
import GoogleSignIn
import UIKit

// One interactive OAuth session per user-initiated transfer. No observers, scheduled
// work, sign-in restoration at launch, or stored destination in the ledger.
@MainActor final class SheetTransfer {
    private static var signingIn = false
    private static let scope = "https://www.googleapis.com/auth/drive.file"
    private let user: GIDGoogleUser
    let account: String
    private init(user: GIDGoogleUser, account: String) {
        self.user = user
        self.account = account
    }
    static func handleCallback(_ url: URL) {
        if signingIn { _ = GIDSignIn.sharedInstance.handle(url) }
    }
    static func authorize() async throws -> SheetTransfer {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
            id.hasSuffix(".apps.googleusercontent.com"), !id.hasPrefix("REPLACE")
        else {
            throw TransferError.configuration
        }
        guard !signingIn,
            var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController
        else {
            throw TransferError.auth
        }
        signingIn = true
        defer { signingIn = false }
        while let top = presenter.presentedViewController { presenter = top }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(
                withPresenting: presenter, hint: nil, additionalScopes: [scope])
            guard result.user.grantedScopes?.contains(scope) == true, let id = result.user.userID else {
                throw TransferError.auth
            }
            return SheetTransfer(user: result.user, account: result.user.profile?.email ?? id)
        } catch {
            if (error as NSError).code == GIDSignInError.canceled.rawValue { throw CancellationError() }
            throw TransferError.auth
        }
    }
    private func execute(_ query: GTLRSheetsQuery, writing: Bool) async throws -> GTLRSheets_Spreadsheet {
        guard let id = user.userID, GIDSignIn.sharedInstance.currentUser?.userID == id,
            user.grantedScopes?.contains(Self.scope) == true
        else { throw TransferError.auth }
        let service = GTLRSheetsService()
        service.authorizer = user.fetcherAuthorizer
        service.isRetryEnabled = false
        return try await withCheckedThrowingContinuation { continuation in
            service.executeQuery(query) { [service] _, response, error in
                _ = service
                if let error = error as NSError? {
                    switch error.code {
                    case 401: continuation.resume(throwing: TransferError.auth)
                    case 403, 404: continuation.resume(throwing: TransferError.access)
                    default: continuation.resume(throwing: writing ? TransferError.write : TransferError.read)
                    }
                } else if let sheet = response as? GTLRSheets_Spreadsheet {
                    continuation.resume(returning: sheet)
                } else {
                    continuation.resume(throwing: writing ? TransferError.write : TransferError.read)
                }
            }
        }
    }

    func export(_ archive: SheetArchive) async throws -> URL {
        let data = try await Task.detached(priority: .userInitiated) { try archive.matrix() }.value
        try Task.checkCancellation()
        let document = GTLRSheets_Spreadsheet()
        let info = GTLRSheets_SpreadsheetProperties()
        info.title = "차곡 가계부 · " + Seoul.text(Date(), "yyyy-MM-dd HHmmss")
        info.timeZone = "Asia/Seoul"
        document.properties = info
        let tab = GTLRSheets_Sheet()
        let properties = GTLRSheets_SheetProperties()
        properties.title = "거래"
        let grid = GTLRSheets_GridProperties()
        grid.frozenRowCount = 1
        grid.rowCount = NSNumber(value: data.count)
        grid.columnCount = NSNumber(value: SheetArchive.columns.count)
        properties.gridProperties = grid
        tab.properties = properties
        let block = GTLRSheets_GridData()
        block.rowData = data.map { source in
            let row = GTLRSheets_RowData()
            row.values = source.map { cell in
                let value = GTLRSheets_ExtendedValue()
                switch cell {
                case .text(let text): value.stringValue = text
                case .number(let number): value.numberValue = NSNumber(value: number)
                case .flag(let flag): value.boolValue = NSNumber(value: flag)
                }
                let result = GTLRSheets_CellData()
                result.userEnteredValue = value
                return result
            }
            return row
        }
        tab.data = [block]
        document.sheets = [tab]
        // One create request including the header and data. Existing documents are never written.
        let query = GTLRSheetsQuery_SpreadsheetsCreate.query(withObject: document)
        query.fields = "spreadsheetId"
        let response = try await execute(query, writing: true)
        guard let raw = response.spreadsheetId, let id = try? SheetArchive.documentID(raw),
            let url = URL(string: "https://docs.google.com/spreadsheets/d/" + id + "/edit")
        else { throw TransferError.write }
        return url
    }

    func read(_ input: String) async throws -> [[SheetCell]] {
        let query = GTLRSheetsQuery_SpreadsheetsGet.query(
            withSpreadsheetId: try SheetArchive.documentID(input))
        query.ranges = ["'거래'"]
        query.fields = "sheets(properties(title),data(rowData(values(userEnteredValue))))"
        let result = try await execute(query, writing: false)
        guard let tab = result.sheets?.first(where: { $0.properties?.title == "거래" }),
            let blocks = tab.data, blocks.count == 1, let rows = blocks.first?.rowData
        else { throw TransferError.invalidSheet }
        guard rows.count <= SheetArchive.limit + 1 else { throw TransferError.limit }
        return try rows.enumerated().map { index, row in
            try (row.values ?? []).map { cell -> SheetCell in
                guard let value = cell.userEnteredValue else { return .text("") }
                if let s = value.stringValue { return .text(s) }
                if let flag = value.boolValue { return .flag(flag.boolValue) }
                if let n = value.numberValue, let exact = Int64(exactly: n.doubleValue) {
                    return .number(exact)
                }
                // Never import a calculated value, a formula, or a fractional won amount.
                throw TransferError.row(index + 1)
            }
        }
    }
}
