import Foundation

struct Correction: Codable, Sendable, Equatable {
    var source: String
    var original: String
    var merchant: String
    var category: String
    var excluded: Bool
    var kind: Kind
    var amount: Int64?
    var key: String {
        [
            Parser.normalize(source), Parser.normalize(original), kind.rawValue,
            amount.map(String.init) ?? "all",
        ].joined(separator: "|")
    }
    var scope: String { [source, original, amount?.won].compactMap { $0 }.joined(separator: " · ") }
}
struct RuleChange: Sendable {
    let key: String
    let before: Correction?
    let after: Correction
}

extension Entry {
    var isDelivery: Bool { ["배달의민족", "배민", "쿠팡이츠", "요기요", "배달"].contains(where: key.contains) }
    var correction: Correction? {
        guard parts == nil, let p = proposal, let raw = p.initialMerchant, !raw.isEmpty, !key.isEmpty,
            !deleted, !linked, move == nil, p.initialKind == kind, kind == .expense || kind == .income,
            value > 0,
            source != "Google 시트", !source.isEmpty, !raw.contains("•"),
            categories.contains(category),
            raw != merchant || category != p.initialCategory || excluded != p.initialExcluded
        else { return nil }
        let ambiguous = [
            "이니시스", "kg이니시스", "kcp", "나이스페이", "토스페이먼츠", "네이버페이", "카카오페이", "페이코", "결제", "카드", "입금", "단축어",
            "알림",
        ]
        guard !ambiguous.contains(Parser.normalize(raw)), !merchant.contains("•") else { return nil }
        return rule(original: raw)
    }
    func rule(original: String) -> Correction {
        let n = Parser.normalize(original)
        let scoped =
            move != nil || kind == .income
            || ["이니시스", "kcp", "나이스페이", "토스페이먼츠", "네이버페이", "카카오페이", "쿠팡", "페이코"].contains(where: n.contains)
        return Correction(
            source: source, original: original, merchant: Parser.safe(merchant), category: category,
            excluded: excluded, kind: kind, amount: scoped ? amount : nil)
    }
    var comparableName: String {
        var n = paymentKey
        for (variant, alias) in [
            ("에스씨케이컴퍼니", "스타벅스"), ("sck컴퍼니", "스타벅스"), ("스타벅스코리아", "스타벅스"), ("우아한형제들", "배달의민족"),
            ("배민", "배달의민족"),
        ] {
            if n.hasPrefix(variant) {
                n = alias + n.dropFirst(variant.count)
                break
            }
        }
        return n
    }
    func related(to other: Entry) -> Bool {
        let a = comparableName
        let b = other.comparableName
        guard !a.isEmpty && !b.isEmpty else { return false }
        return a == b || (min(a.count, b.count) >= 4 && (a.hasPrefix(b) || b.hasPrefix(a)))
    }
    func duplicateReason(_ other: Entry) -> String {
        let gap = Int(abs(date.timeIntervalSince(other.date)))
        let timing = dayOnly || other.dayOnly ? "같은 날짜" : "\(gap)초 차이"
        let label = key == other.key && !key.isEmpty ? "같은 사용처" : related(to: other) ? "비슷한 사용처" : "사용처 확인 필요"
        return "같은 금액 · " + timing + " · " + label
    }
}

extension Ledger {
    func personalize(_ row: inout Entry) {
        guard row.proposal != nil else { return }
        let original = row.merchant
        row.proposal?.initialKind = row.kind
        row.proposal?.initialMerchant = original
        if row.move == nil, !original.isEmpty,
            let rule = prefs.corrections?[row.rule(original: original).key],
            rule.amount == nil || rule.amount == row.amount
        {
            row.merchant = rule.merchant
            row.category = rule.category
            row.excluded = rule.excluded
            row.proposal?.personal = true
        }
        row.proposal?.initialCategory = row.category
        row.proposal?.initialExcluded = row.excluded
    }

    mutating func rememberOnConfirmation(_ snapshot: Entry) throws -> Reversal {
        guard var row = item(snapshot.id), row.revision == snapshot.revision, row.correction != nil else {
            throw LedgerError.changed
        }
        let enabled = row.proposal?.optedIn != true
        row.proposal?.optedIn = enabled ? true : nil
        return try edit(row)
    }
    func previousPurpose(_ row: Entry) -> Kind? {
        guard row.waiting, row.canLearn, let side = row.move, matches(row).isEmpty else { return nil }
        let prior = rows.filter {
            $0.confirmed && !$0.linked && $0.move?.incoming == side.incoming && $0.source == row.source
                && $0.key == row.key && $0.amount == row.amount && $0.date < row.date
                && $0.move?.account == side.account
        }
        let options = Set(prior.map(\.kind))
        guard options.count == 1, let kind = options.first, kind != .refund && kind != .transfer else {
            return nil
        }
        return kind
    }
    mutating func useDuplicateName(_ current: Entry, prior: Entry) throws -> Reversal {
        guard var base = item(prior.id), base.revision == prior.revision, base.selectable,
            base.kind == .expense,
            let other = item(current.id), other.revision == current.revision, other.duplicateOf == prior.id,
            other.kind == .expense, !other.key.isEmpty, other.amount == base.amount, other.key != base.key
        else { throw LedgerError.changed }
        base.merchant = other.merchant
        if base.category == "미분류" { base.category = Parser.classify(base.merchant, prefs.rules) }
        return try revise(base)
    }
}

struct BudgetPlan: Equatable {
    struct Estimate: Equatable {
        let name: String
        let amount: Int64
    }
    let balance: Int64
    let days: Int
    let pending: [Estimate]
    var reserved: Int64 { pending.reduce(0) { $0 + $1.amount } }
    var spendable: Int64 { balance - reserved }
    var daily: Int64 { max(0, spendable) / Int64(days) }

    init?(_ book: Ledger, month: Date, now: Date, includeWithoutLimit: Bool = false) {
        let start = Seoul.month(now)
        guard Seoul.month(month) == start,
            let limit = book.prefs.budgets[Seoul.text(start, "yyyy-MM")] ?? (includeWithoutLimit ? 0 : nil)
        else {
            return nil
        }
        let c = Seoul.calendar
        days = c.dateComponents([.day], from: c.startOfDay(for: now), to: Seoul.offset(start, 1)).day ?? 1
        let current = book.list(start, now: now)
        balance = limit - Totals(current).spend
        let last = Seoul.offset(start, -1)
        let earlier = Seoul.offset(start, -2)
        let past = book.rows.filter { $0.confirmed && $0.date >= earlier && $0.date < start }
        let refunds = Set(
            book.rows.compactMap { $0.confirmed && $0.kind == .refund && $0.date <= now ? $0.original : nil })
        let charged = Set(current.filter { $0.kind == .expense }.map { $0.key + "|" + String($0.value) })
        let fixedCharged = Set(current.filter { $0.kind == .expense && $0.fixed }.map(\.key))
        let fixed = past.filter {
            $0.kind == .expense && !$0.excluded && !$0.key.isEmpty && $0.fixed && !refunds.contains($0.id)
        }
        pending = Dictionary(grouping: fixed, by: \.key).compactMap { key, group -> Estimate? in
            guard group.count == 2, let a = group.first(where: { $0.date >= last }),
                let b = group.first(where: { $0.date < last }), a.value == b.value, a.method == b.method,
                !fixedCharged.contains(key), !charged.contains(key + "|" + String(a.value))
            else { return nil }
            return Estimate(name: a.merchant, amount: a.value)
        }.sorted { $0.name < $1.name }
    }
}

struct ExpenseChange: Equatable, Sendable {
    let name: String
    let amount: Int64
    let count: Int
    let oldCount: Int
    let refunds: Int64
    var explanation: String {
        let frequency = count == oldCount ? "결제 \(count)회로 동일" : "결제 \(oldCount)회 → \(count)회"
        let extra = refunds == 0 ? "" : " · 환불 " + abs(refunds).won + (refunds > 0 ? " 증가" : " 감소")
        return name + " · " + abs(amount).won + (amount > 0 ? " 증가" : " 감소") + " · " + frequency + extra
    }
}
extension Ledger {
    func costChanges(_ category: String, month: Date, filter: Filter, now: Date) -> [ExpenseChange] {
        let change = CategoryChange(book: self, month: month, now: now, base: filter, category: category)
        func parts(_ rows: [Entry]) -> [String: [Entry]] {
            Dictionary(grouping: rows) { $0.merchant.isEmpty ? "사용처 미입력" : $0.merchant }
        }
        let a = parts(change.current.rows)
        let b = parts(change.previous.rows)
        guard !a.isEmpty && !b.isEmpty else { return [] }
        return Set(a.keys).union(b.keys).compactMap { name -> ExpenseChange? in
            let x = a[name] ?? []
            let y = b[name] ?? []
            let tx = Totals(x, include: true)
            let ty = Totals(y, include: true)
            guard tx.spend != ty.spend else { return nil }
            return ExpenseChange(
                name: name, amount: tx.spend - ty.spend, count: x.filter { $0.kind == .expense }.count,
                oldCount: y.filter { $0.kind == .expense }.count, refunds: tx.refunds - ty.refunds)
        }.sorted { abs($0.amount) == abs($1.amount) ? $0.name < $1.name : abs($0.amount) > abs($1.amount) }
    }
}

extension RecurringSeries {
    var pattern: String {
        let days = payments.map { Seoul.calendar.component(.day, from: $0.date) }
        let spread = (days.max() ?? 0) - (days.min() ?? 0)
        let methods = Set(payments.map(\.method).filter { !$0.isEmpty })
        let method = methods.count == 1 ? " · " + (methods.first ?? "") : ""
        let label =
            payments.count > months
            ? "한 달에 여러 번 결제 · 반복 구매인지 확인해 주세요"
            : (spread <= 4 ? "매월 \(days.min() ?? 1)일 전후 한 번씩" : "월 1회 · 결제일이 달라요")
        return label + method
    }
}

struct FlexibleBill: Identifiable, Equatable {
    let rows: [Entry]
    var id: UUID { rows[0].id }
    static func find(_ book: Ledger, now: Date) -> [Self] {
        let current = Seoul.month(now)
        let values = book.rows.filter {
            $0.confirmed && $0.date <= now && $0.date >= Seoul.offset(current, -3)
        }
        let refunded = Set(values.compactMap(\.original))
        let expenses = values.filter {
            $0.kind == .expense && !$0.fixed && !$0.excluded && !$0.key.isEmpty
                && $0.recurringDeclined != true && !refunded.contains($0.id)
        }
        return Dictionary(grouping: expenses, by: \.key).values.compactMap { group -> Self? in
            let rows = group.sorted { $0.date > $1.date }
            guard let first = rows.first, rows.count >= 3, Set(rows.map(\.amount)).count > 1,
                Set(rows.map(\.method)).count == 1, Set(rows.map(\.category)).count == 1,
                ["주거·통신", "보험", "구독", "육아·돌봄"].contains(first.category),
                rows.enumerated().allSatisfy({
                    Seoul.month($0.element.date) == Seoul.offset(first.date, -$0.offset)
                })
            else { return nil }
            let days = rows.map { Seoul.calendar.component(.day, from: $0.date) }
            guard (days.max() ?? 0) - (days.min() ?? 0) <= 5 else { return nil }
            return Self(rows: rows)
        }.sorted { $0.rows[0].merchant < $1.rows[0].merchant }
    }
}

extension Ledger {
    mutating func dismissBill(_ bill: FlexibleBill) throws -> Reversal {
        guard var row = bill.rows.first, row.confirmed else { throw LedgerError.changed }
        row.recurringDeclined = true
        return try edit(row)
    }
}

/// Both disclosure and drill-down use the same filter and the same Seoul cutoff.
struct CategoryChange {
    struct Period {
        let month: Date
        let rows: [Entry]
        var amount: Int64 { Totals(rows, include: true).spend }
        var days: Int { Set(rows.map { Seoul.calendar.startOfDay(for: $0.date) }).count }
    }
    let current: Period
    let previous: Period
    let filter: Filter
    let through: Int?
    var delta: Int64? {
        guard !current.rows.isEmpty, !previous.rows.isEmpty else { return nil }
        return current.amount - previous.amount
    }
    var breakdown: String? {
        guard let delta else { return nil }
        let x = current.rows.filter(\.isDelivery)
        let y = previous.rows.filter(\.isDelivery)
        guard !x.isEmpty || !y.isEmpty else { return nil }
        let part = Totals(x, include: true).spend - Totals(y, include: true).spend
        func describe(_ n: Int64) -> String { n == 0 ? "변동 없음" : abs(n).won + (n > 0 ? " 증가" : " 감소") }
        return "배달 " + describe(part) + " · 나머지 " + describe(delta - part)
    }
    init(book: Ledger, month: Date, now: Date, base: Filter, category: String) {
        let start = Seoul.month(month)
        let day = start == Seoul.month(now) ? Seoul.calendar.component(.day, from: now) : nil
        through = day
        var f = base
        f.category = category
        f.spendingOnly = true
        filter = f
        func period(_ date: Date) -> Period {
            let rows = book.list(date, f, now: now, analysis: true).filter {
                Seoul.calendar.component(.day, from: $0.date) <= (day ?? 31)
            }
            return Period(month: date, rows: rows)
        }
        current = period(start)
        previous = period(Seoul.offset(start, -1))
    }
    static func category(for question: String) -> String? {
        let text = Parser.normalize(question)
        if let direct = categories.first(where: { text.contains(Parser.normalize($0)) }) { return direct }
        if ["외식", "밥값", "배달"].contains(where: text.contains) { return "식비" }
        if text.contains("커피") { return "카페" }
        return nil
    }
}

extension Ledger {
    func aliasOptions(_ row: Entry) -> [Correction] {
        guard row.selectable, row.kind == .expense, row.proposal?.personal != true,
            row.move == nil, !row.key.isEmpty, row.category == "미분류", prefs.rules[row.key] == nil,
            let rules = prefs.corrections
        else { return [] }
        return rules.values.filter {
            $0.kind == row.kind && $0.source == row.source && $0.category != "미분류"
                && ($0.amount == nil || $0.amount == row.amount) && Parser.normalize($0.original) != row.key
        }.sorted { $0.key < $1.key }
    }
    mutating func useSimilarCategory(_ rule: Correction, for snapshot: Entry) throws -> Reversal {
        guard let entry = item(snapshot.id), snapshot.revision == entry.revision,
            aliasOptions(entry).contains(rule)
        else { throw LedgerError.changed }
        return try classifyProposals([entry], as: rule.category)
    }
}
