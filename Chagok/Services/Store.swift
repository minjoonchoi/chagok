import Foundation
import SwiftData

@Model final class LocalRecord {
    @Attribute(.unique) var key: String
    var payload: Data
    init(_ key: String, _ payload: Data) {
        self.key = key
        self.payload = payload
    }
}

extension Notification.Name {
    static let ledgerChanged = Notification.Name("haru.ledger.changed")
}

// Single process, one actor. Contexts never survive a suspension or cross actor boundaries.
actor Store {
    static let shared = Store()
    private var container: ModelContainer?
    private var cached: Ledger?
    private let ephemeral: Bool
    init(memory: Bool = false) {
        #if DEBUG
            ephemeral =
                memory || ProcessInfo.processInfo.arguments.contains("-testStore")
                || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        #else
            ephemeral = memory
        #endif
    }
    private func open() throws -> ModelContainer {
        if let container { return container }
        let config = ModelConfiguration(isStoredInMemoryOnly: ephemeral, cloudKitDatabase: .none)
        let store = try ModelContainer(for: LocalRecord.self, configurations: config)
        container = store
        return store
    }
    func read() throws -> Ledger {
        if let cached { return cached }
        let context = ModelContext(try open())
        context.autosaveEnabled = false
        var state = Ledger()
        let records = try context.fetch(FetchDescriptor<LocalRecord>())
        let decoder = JSONDecoder()
        for record in records {
            if record.key == "settings" {
                state.prefs = try decoder.decode(Preferences.self, from: record.payload)
            } else {
                let row = try decoder.decode(Entry.self, from: record.payload)
                guard row.id.uuidString == record.key else { throw LedgerError.storage }
                state.rows.append(row)
            }
        }
        if records.isEmpty {
            #if DEBUG
                if ephemeral && ProcessInfo.processInfo.arguments.contains("-fixtures") {
                    state = try Ledger.demo()
                }
            #endif
            try persist(state, previous: nil)
        } else if !records.contains(where: { $0.key == "settings" }) {
            throw LedgerError.storage
        }
        cached = state
        return state
    }

    private func persist(_ next: Ledger, previous: Ledger?) throws {
        let context = ModelContext(try open())
        context.autosaveEnabled = false
        let encoder = JSONEncoder()
        func save(_ key: String, _ data: Data) throws {
            let find = FetchDescriptor<LocalRecord>(
                predicate: #Predicate<LocalRecord> { record in record.key == key })
            if let value = try context.fetch(find).first {
                value.payload = data
            } else {
                context.insert(LocalRecord(key, data))
            }
        }
        if next.prefs != previous?.prefs { try save("settings", encoder.encode(next.prefs)) }
        for (index, row) in next.rows.enumerated() {
            if let previous, previous.rows.indices.contains(index), previous.rows[index] == row { continue }
            try save(row.id.uuidString, encoder.encode(row))
        }
        try context.save()
    }

    @discardableResult
    func update<T: Sendable>(_ action: @Sendable (inout Ledger) throws -> T) throws -> T {
        let old = try read()
        var next = old
        let result = try action(&next)
        if old != next {
            try persist(next, previous: old)
            cached = next
            NotificationCenter.default.post(name: .ledgerChanged, object: nil)
        }
        return result
    }
    func reload() throws -> Ledger {
        cached = nil
        return try read()
    }
}

#if DEBUG
    extension Ledger {
        static func demo() throws -> Ledger {
            var book = Ledger()
            let now = Date()
            if ProcessInfo.processInfo.arguments.contains("-proposals") {
                _ = try book.receive(Notice(title: "봄식당", body: "승인 12,500원", source: "카드", time: now))
                _ = try book.receive(Notice(title: "오후 커피", body: "결제 4,800원", source: "거래 문자", time: now))
                return book
            }
            if ProcessInfo.processInfo.arguments.contains("-transferPair") {
                _ = try book.receive(
                    Notice(title: "김민서", body: "계좌 **1111 출금 50,000원", source: "신한은행", time: now))
                _ = try book.receive(
                    Notice(title: "김민서", body: "계좌 **2222 입금 50,000원", source: "카카오뱅크", time: now))
                return book
            }
            let examples: [(String, String, Int64)] = [
                ("봄식당", "식비", 12500), ("오후 커피", "카페", 4800), ("동네마트", "장보기", 58100), ("버스", "교통", 1550),
                ("돌봄 교실", "육아·돌봄", 150000), ("관리비", "주거·통신", 224000), ("급여", "기타", 3_000_000),
            ]
            for m in 0..<6 {
                let month = Seoul.offset(now, -m)
                let anchor = m == 0 ? now : month + 86400 * 15
                for (n, x) in examples.enumerated() {
                    let when = max(month, anchor - Double(n) * 3500)
                    try book.put(
                        Entry(
                            author: book.prefs.author, date: when, kind: n == 6 ? .income : .expense,
                            amount: x.2 + Int64(m * 1300), merchant: x.0, category: x.1, method: "카드",
                            source: "가상카드", fixed: n == 5))
                }
            }
            try book.put(
                Entry(author: book.prefs.author, date: now, amount: 3200, merchant: "모닝빵", category: "식비"))
            _ = try book.ingest(Notice(title: "봄식당", body: "카드 승인 12,500원", source: "가상은행", time: now))
            _ = try book.ingest(Notice(body: "김민수에게 50,000원 송금", source: "가상은행", time: now))
            book.prefs.budgets[Seoul.text(now, "yyyy-MM")] = 1_100_000
            if ProcessInfo.processInfo.arguments.contains("-offline") {
                book.prefs.failure = .offline
                book.prefs.destination = Destination(account: "test", document: "test", tab: 1)
            }
            return book
        }
    }
#endif
