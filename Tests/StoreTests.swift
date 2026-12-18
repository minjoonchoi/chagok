#if !SWIFT_PACKAGE
    import Testing
    import Foundation
    @testable import Haru

    @Test func simultaneousIntentWrites() async throws {
        let store = Store(memory: true)
        let input = card
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask { _ = try await store.update { try $0.ingest(input) } }
            }
            try await group.waitForAll()
        }
        let book = try await store.reload()
        #expect(book.rows.count == 6)
        #expect(book.inbox.count == 6)
        #expect(Totals(book.rows).spend == 0)
        _ = try await store.update { try $0.confirm(book.questions.filter(\.selectable)) }
        let committed = try await store.reload()
        #expect(Totals(committed.rows).spend == 12500 && committed.inbox.count == 5)
    }

    @Test func atomicFailureAndReload() async throws {
        let store = Store(memory: true)
        let entry = sample()
        try await store.update { try $0.put(entry) }
        do {
            try await store.update { state -> Void in
                state.rows.removeAll()
                throw LedgerError.changed
            }
        } catch LedgerError.changed {}
        let state = try await store.reload()
        #expect(state.rows.first?.id == entry.id)
    }
#endif
