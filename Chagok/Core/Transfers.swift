import Foundation

struct BankAccount: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var alias = ""
    var owned = false
    var label: String { alias.isEmpty ? id : alias + " · " + id }
    static let banks = [
        "토스뱅크", "카카오뱅크", "국민은행", "신한은행", "우리은행", "하나은행", "농협은행", "기업은행", "케이뱅크", "새마을금고", "우체국", "부산은행",
        "대구은행", "SC제일은행",
    ]
    static let mask =
        #"(?:내\s*)?(?:계좌(?:번호)?|통장)\s*[:：]?\s*(?:끝\s*(?:네\s*자리|자리)|[*•●Xx]+)\s*[- ]?([0-9]{4})(?![\d원,-])"#
    static func detect(_ text: String, source: String) -> String? {
        let matches = text.matches(
            of:
                #/(?:내\s*)?(?:계좌(?:번호)?|통장)\s*[:：]?\s*(?:끝\s*(?:네\s*자리|자리)|[*•●Xx]+)\s*[- ]?([0-9]{4})(?![\d원,-])/#
        )
        guard matches.count == 1, let match = matches.first,
            text.range(of: #"상대|받는\s*계좌|보낸\s*계좌|수취|입금할|가상계좌|인증|카드"#, options: .regularExpression) == nil
        else { return nil }
        let label = (source + " " + text).replacingOccurrences(of: "KB스타뱅킹", with: "국민은행")
            .replacingOccurrences(of: "신한 SOL뱅크", with: "신한은행")
        let found = banks.filter { label.contains($0) }
        guard found.count == 1 else { return nil }
        return found[0] + " •" + String(match.1)
    }
}
struct Movement: Codable, Equatable, Sendable {
    var incoming: Bool
    var account: String?
    var group: UUID?
    var automatic = false
    var rejected: Set<UUID> = []
    var priorKind: Kind?
    var priorExcluded: Bool?
}
struct TransferRule: Codable, Equatable, Hashable, Sendable {
    let accounts: [String]
    let peers: [String]
    init?(_ a: Entry, _ b: Entry) {
        guard let x = a.move?.account, let y = b.move?.account, x != y else { return nil }
        accounts = [x, y].sorted()
        peers = x < y ? [a.key, b.key] : [b.key, a.key]
    }
}
struct Directory: Codable, Equatable, Sendable {
    var accounts: [String: BankAccount] = [:]
    var rules: Set<TransferRule> = []
    mutating func save(_ account: BankAccount) {
        accounts[account.id] = account
        if !account.owned { rules = rules.filter { !$0.accounts.contains(account.id) } }
    }
}
extension Entry {
    var linked: Bool { move?.group != nil }
    var shadow: Bool { linked && move?.incoming == true }
    var waiting: Bool {
        proposal?.warnings.isEmpty != false && !deleted && move != nil
            && (review == .transfer || review == .incoming)
    }
    var canLearn: Bool { !key.isEmpty && !["알림", "입금", "출금", "송금", "이체", "은행", "계좌", "내계좌"].contains(key) }
    var dayOnly: Bool { estimated && source.hasSuffix("캡처") }
    var paymentKey: String {
        var name = key
        for prefix in [
            "주식회사", "유한회사", "네이버페이", "토스페이", "카카오페이", "토스뱅크", "신한카드", "국민카드", "현대카드", "삼성카드", "토스",
        ] where name.hasPrefix(prefix) && name.count > prefix.count + 1 {
            name.removeFirst(prefix.count)
        }
        return name
    }
    func sameDirection(as other: Entry) -> Bool {
        if let a = move, let b = other.move {
            if let x = a.account, let y = b.account, x != y { return false }
            return a.incoming == b.incoming
        }
        if let side = move ?? other.move, !side.incoming, kind == .expense || other.kind == .expense,
            !linked && !other.linked && source != other.source && !paymentKey.isEmpty
                && paymentKey == other.paymentKey
        {
            return true
        }
        return kind == other.kind
    }
}
extension Ledger {
    mutating func discover(_ row: Entry) {
        if let key = row.move?.account, prefs.directory.accounts[key] == nil {
            prefs.directory.save(BankAccount(id: key))
        }
    }
    func matches(_ a: Entry) -> [Entry] {
        guard a.waiting, let m = a.move, a.value > 0 else { return [] }
        return rows.filter { b in
            guard b.waiting, let n = b.move, m.incoming != n.incoming, a.amount == b.amount,
                !m.rejected.contains(b.id), !n.rejected.contains(a.id)
            else { return false }
            if let x = m.account, x == n.account { return false }
            if a.dayOnly || b.dayOnly { return Seoul.calendar.isDate(a.date, inSameDayAs: b.date) }
            return abs(a.date.timeIntervalSince(b.date)) <= 180
        }.sorted { abs($0.date.timeIntervalSince(a.date)) < abs($1.date.timeIntervalSince(a.date)) }
    }
    func uniquePartner(_ a: Entry) -> Entry? {
        let options = matches(a)
        guard options.count == 1, let b = options.first, matches(b).count == 1 else { return nil }
        return b
    }
    var questions: [Entry] {
        inbox.filter { !$0.shadow && ($0.move?.incoming != true || uniquePartner($0) == nil) }
    }
    mutating func autoPair(_ id: UUID) throws {
        guard let a = item(id), a.waiting, let b = uniquePartner(a),
            !a.estimated, !b.estimated, a.canLearn, b.canLearn, let rule = TransferRule(a, b),
            prefs.directory.rules.contains(rule),
            rule.accounts.allSatisfy({ prefs.directory.accounts[$0]?.owned == true }),
            !rows.contains(where: {
                !$0.deleted && $0.review == .duplicate && ($0.duplicateOf == a.id || $0.duplicateOf == b.id)
            })
        else { return }
        _ = try resolve(a, b, automatic: true)
    }
    mutating func resolve(
        _ a: Entry, _ b: Entry, separate: Bool = false, remember: Bool = false, automatic: Bool = false
    ) throws -> Reversal {
        guard item(a.id)?.revision == a.revision, item(b.id)?.revision == b.revision,
            matches(a).contains(where: { $0.id == b.id })
        else { throw LedgerError.changed }
        let before = prefs.directory
        let rule = TransferRule(a, b)
        if !separate {
            for id in [a.move?.account, b.move?.account].compactMap({ $0 }) {
                prefs.directory.accounts[id]?.owned = true
            }
            if remember, a.canLearn, b.canLearn, let rule { prefs.directory.rules.insert(rule) }
        } else if let rule {
            prefs.directory.rules.remove(rule)
        }
        let group = UUID()
        for var row in [a, b] {
            if row.proposal == nil { row.proposal = Proposal(cleanup: row.confirmed || row.sent > 0) }
            if separate {
                row.move?.rejected.insert(row.id == a.id ? b.id : a.id)
            } else {
                row.move?.group = group
                row.move?.automatic = automatic
                row.move?.priorKind = row.kind
                row.move?.priorExcluded = row.excluded
                row.kind = .transfer
                row.excluded = true
                row.review = .ready
            }
            try put(row, linking: true)
        }
        return Reversal(
            before: [a, b], after: [a, b].compactMap { item($0.id) }, ruleKey: nil, previousRule: nil,
            oldDirectory: before, newDirectory: prefs.directory)
    }
    func partner(_ a: Entry) -> Entry? {
        guard let group = a.move?.group else { return nil }
        return rows.first { !$0.deleted && $0.id != a.id && $0.move?.group == group }
    }
    mutating func unlink(_ a: Entry) throws -> Reversal {
        guard let b = partner(a), item(a.id)?.revision == a.revision else { throw LedgerError.changed }
        let before = prefs.directory
        if let rule = TransferRule(a, b) { prefs.directory.rules.remove(rule) }
        for var row in [a, b] {
            if row.proposal == nil { row.proposal = Proposal(cleanup: row.confirmed || row.sent > 0) }
            row.kind = row.move?.priorKind ?? .transfer
            row.excluded = row.move?.priorExcluded ?? false
            row.review = row.move?.incoming == true ? .incoming : .transfer
            row.move?.group = nil
            row.move?.automatic = false
            row.move?.rejected.insert(row.id == a.id ? b.id : a.id)
            try put(row, linking: true)
        }
        return Reversal(
            before: [a, b], after: [a, b].compactMap { item($0.id) }, ruleKey: nil, previousRule: nil,
            oldDirectory: before, newDirectory: prefs.directory)
    }
}
