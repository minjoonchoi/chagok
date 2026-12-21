#if !SWIFT_PACKAGE
    import Testing
    import Foundation
    import UIKit
    @testable import Haru

    @MainActor @Test func compiledIllustrationsLoadFromAppBundle() {
        let stamps = (categories + Kind.allCases.filter { $0 != .expense }.map(\.rawValue)).map {
            CategoryStamp.asset(for: $0)
        }
        #expect(Set(stamps).count == 16)
        let poses = ["learning", "saving", "steady", "watching"] + FriendScene.allCases.map(\.rawValue)
        let assets = LedgerFriend.allCases.flatMap { friend in poses.map {friend.asset($0)} }
        #expect(Set(assets).count == 36)
        for name in stamps + assets {
            let image = UIImage(named: name)
            #expect(image != nil, "Cannot load \(name) from the compiled asset catalog")
        }
    }

    @Test func coldPersonalRuleAndUndo() async throws {
        let store = Store(memory: true)
        _ = try await store.receive(card, now: noon)
        let change = try await store.update { book in
            var row = try #require(book.inbox.first)
            row.category = "기타"
            _ = try book.revise(row, remember: true)
            return try book.confirm(book.inbox)
        }
        await store.discardCache()
        let next = Notice(title: "봄식당", body: "카드 승인 6,000원", source: card.source)
        _ = try await store.receive(next, now: noon + 86400)
        let reloaded = try await store.reload()
        #expect(reloaded.inbox.first?.category == "기타")
        try await store.update { try $0.undo(change) }
        let restored = try await store.reload()
        #expect(restored.prefs.corrections?.isEmpty != false)
        #expect(restored.inbox.count == 2)
    }

    @Test func pendingPreviewSurvivesColdReceiptButNotConfirmation() async throws {
        let store = Store(memory: true)
        _ = try await store.read()
        await store.discardCache()
        let notice = Notice(title: "달빛점", body: "승인 7,700원 잔액 888,888원", source: "토스")
        let saved = try await store.saveDelivery(notice, now: noon)
        let job = try #require(saved.input)
        let cold = try await store.reload()
        let row = try #require(cold.inbox.first)
        #expect(row.proposal?.notice?.body == "승인 7,700원 잔액 •••")
        _ = try await store.update { try $0.confirm([row]) }
        let applied = try await store.update { try $0.applyHint(ProposalHint(merchant: "달빛점", category: "식비"), to: job) }
        let result = try await store.reload()
        #expect(!applied && result.rows[0].proposal == nil && result.rows[0].confirmed)
    }

    @Test func simultaneousIntentWrites() async throws {
        let store = Store(memory: true)
        _ = try await store.read()
        await store.discardCache()
        let input = card
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask { _ = try await store.receive(input) }
            }
            try await group.waitForAll()
        }
        let book = try await store.reload()
        #expect(book.rows.count == 6)
        #expect(book.prefs.receipts?["unattributed"]?.activity?.filter(\.stored).count == 6)
        #expect(book.inbox.count == 6)
        #expect(Totals(book.rows).spend == 0)
        _ = try await store.update { try $0.confirm(book.questions.filter(\.selectable)) }
        let committed = try await store.reload()
        #expect(Totals(committed.rows).spend == 12500 && committed.inbox.count == 5)
    }

    @Test func coldIntentKeepsHistoryAndFindsMovedEvent() async throws {
        let store = Store(memory: true)
        var notice = card
        notice.source = "토스"
        notice.eventKey = "synthetic"
        _ = try await store.receive(notice, now: noon)
        let changed = try await store.update { ledger -> Entry in
            var entry = ledger.rows[0]
            entry.date = noon - 86400 * 10
            try ledger.put(entry)
            return entry
        }
        await store.discardCache()
        _ = try await store.receive(notice, now: noon + 1)
        _ = try await store.receive(Notice(source: "토스"), now: noon + 2)
        _ = try await store.receive(card, now: noon + 3)
        let book = try await store.read()
        #expect(book.rows.count == 2 && book.item(changed.id)?.date == changed.date)
        #expect(book.prefs.receipts?["토스"]?.lastRecorded == noon)
        #expect(book.prefs.receipts?["토스"]?.lastDuplicate == noon + 1)
        #expect(book.prefs.receipts?["토스"]?.outcome == .empty)
    }

    @Test func coldReceiptPreservesRefundAndMidnightDuplicate() async throws {
        let store = Store(memory: true)
        let midnight = day("2026-12-17T00:00:00")
        let original = sample(date: midnight - 180)
        try await store.update { try $0.put(original) }
        await store.discardCache()
        var payment = card
        payment.time = midnight
        _ = try await store.receive(payment, now: midnight)
        let refund = Notice(title: "봄식당", body: "부분 취소 2,500원", time: noon + 86400)
        _ = try await store.receive(refund, now: noon + 86400)
        let book = try await store.reload()
        #expect(book.inbox.count == 2)
        #expect(book.inbox.contains { $0.duplicateOf == original.id })
        #expect(book.inbox.contains { $0.original == original.id })
        #expect(Totals(book.rows).spend == 12500)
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
