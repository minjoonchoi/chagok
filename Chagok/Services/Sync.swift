import GoogleSignIn
import UIKit

@MainActor final class Sync {
    static let shared = Sync()
    private let scope = "https://www.googleapis.com/auth/drive.file"
    private var running = false
    private var repeatRequested = false
    private let store = Store.shared
    var configured: Bool {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String else {
            return false
        }
        return id.hasSuffix(".apps.googleusercontent.com") && !id.hasPrefix("REPLACE")
    }
    func signIn() async throws -> String {
        guard configured else { throw SyncFailure.configuration }
        guard
            var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController
        else {
            throw SyncFailure.auth
        }
        while let top = presenter.presentedViewController { presenter = top }
        let result = try await GIDSignIn.sharedInstance.signIn(
            withPresenting: presenter, hint: nil, additionalScopes: [scope])
        guard result.user.grantedScopes?.contains(scope) == true, let id = result.user.userID else {
            throw SyncFailure.auth
        }
        if let dest = try await store.read().prefs.destination, id != dest.account {
            throw LedgerError.conflict
        }
        return result.user.profile?.email ?? id
    }
    func connect() async throws {
        guard let user = GIDSignIn.sharedInstance.currentUser, let account = user.userID else {
            throw SyncFailure.auth
        }
        let book = try await store.read()
        if let target = book.prefs.destination {
            guard target.account == account else { throw LedgerError.conflict }
        } else {
            let dest = try await SheetsClient(token: user.accessToken.tokenString).create(account: account)
            try await store.update { state in
                guard state.prefs.destination == nil else { throw LedgerError.conflict }
                state.prefs.destination = dest
            }
        }
        await run(force: true)
    }
    private func token(for dest: Destination) async throws -> String {
        guard configured else { throw SyncFailure.configuration }
        let google = GIDSignIn.sharedInstance
        do {
            if google.currentUser == nil { _ = try await google.restorePreviousSignIn() }
            guard let user = google.currentUser, user.userID == dest.account,
                user.grantedScopes?.contains(scope) == true
            else { throw SyncFailure.auth }
            let refreshed = try await user.refreshTokensIfNeeded()
            guard refreshed.userID == dest.account else { throw SyncFailure.auth }
            return refreshed.accessToken.tokenString
        } catch is URLError { throw SyncFailure.offline } catch { throw SyncFailure.auth }
    }
    func run(force: Bool = false) async {
        if running {
            repeatRequested = true
            return
        }
        running = true
        defer {
            running = false
            if repeatRequested {
                repeatRequested = false
                Task { await self.run() }
            }
        }
        for attempt in 0...2 {
            guard let book = try? await store.read(), let target = book.prefs.destination,
                target.document != "test", force || book.rows.contains(where: \.pending)
            else { return }
            do {
                let key = try await token(for: target)
                let done = try await SheetsClient(token: key).upload(book, to: target)
                try await store.update { state in
                    guard state.prefs.destination == target else { throw SyncFailure.auth }
                    state.acknowledge(done)
                }
                return
            } catch {
                let failure = (error as? SyncFailure) ?? .offline
                _ = try? await store.update { $0.prefs.failure = failure }
                guard failure == .offline, attempt < 2 else { return }
                do { try await Task.sleep(for: .seconds(attempt == 0 ? 1 : 3)) } catch { return }
            }
        }
    }
}
