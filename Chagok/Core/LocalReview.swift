import Foundation

// Never change the transaction's original label just to combine the merchant report.
extension Entry {
    var brand: String {
        let variants = ["스타벅스", "배달의민족", "넷플릭스", "쿠팡이츠", "디즈니플러스"]
        let normalized = comparableName
        if ["starbucks", "starbuckscoffee", "starbuckskorea"].contains(normalized) { return "스타벅스" }
        if normalized == "netflix" || normalized == "netflixcom" { return "넷플릭스" }
        return variants.first { normalized == $0 || (normalized.hasPrefix($0) && normalized.hasSuffix("점")) }
            ?? merchant
    }
    var displayCategory: String { parts?.isEmpty == false ? "품목별 분류" : category }
}

struct PatternSuggestion: Equatable, Sendable {
    let rule: Correction
    let count: Int
    var label: String {
        var values = [rule.category]
        if rule.excluded { values.append("합계에서 뺌") }
        if rule.original != rule.merchant { values.insert(rule.merchant, at: 0) }
        return "지난 \(count)건처럼 " + values.joined(separator: " · ")
    }
}

extension Ledger {
    // Only confirmed, explicitly corrected examples. A contradictory example breaks the run.
    func pattern(for row: Entry) -> PatternSuggestion? {
        guard row.selectable, row.correction == nil, row.kind == .expense, row.move == nil,
            row.proposal?.personal != true, row.proposal?.initialMerchant == row.merchant,
            !row.key.isEmpty, prefs.rules[row.key] == nil, row.parts == nil
        else { return nil }
        let currentRule = row.rule(original: row.merchant)
        let scope = currentRule.key
        guard prefs.corrections?[scope] == nil else { return nil }
        let recent = rows.filter {
            $0.confirmed && $0.date < row.date && $0.source == row.source && $0.kind == row.kind
                && $0.method == row.method && $0.move == nil && $0.merchant.isEmpty == false
                && $0.rule(original: $0.merchant).key == scope
                && (currentRule.amount == nil || $0.value == row.value)
        }.sorted { $0.date > $1.date }.prefix(5)
        let run = recent.prefix {
            $0.wasCorrected == true && $0.category == recent.first?.category
                && $0.excluded == recent.first?.excluded
        }
        guard run.count >= 2, let first = run.first, first.wasCorrected == true,
            run.allSatisfy({
                $0.wasCorrected == true && $0.merchant == first.merchant && $0.category == first.category
                    && $0.excluded == first.excluded && $0.parts == nil
            }),
            row.category != first.category || row.excluded != first.excluded || row.merchant != first.merchant
        else { return nil }
        var copy = row
        copy.category = first.category
        copy.excluded = first.excluded
        guard let rule = copy.correction else { return nil }
        return PatternSuggestion(rule: rule, count: run.count)
    }
    mutating func usePattern(_ suggestion: PatternSuggestion, for snapshot: Entry) throws -> Reversal {
        guard var current = item(snapshot.id), current.revision == snapshot.revision,
            pattern(for: current) == suggestion
        else { throw LedgerError.changed }
        current.merchant = suggestion.rule.merchant
        current.category = suggestion.rule.category
        current.excluded = suggestion.rule.excluded
        return try revise(current)
    }

    // Incoming reimbursements are only hints. Never attribute an account to its owner from a name.
    func settlementEvidence(_ row: Entry) -> Entry? {
        guard row.waiting, row.move?.incoming == true, row.canLearn, matches(row).isEmpty else { return nil }
        let options = rows.filter {
            $0.confirmed && $0.kind == .expense && !$0.excluded && !$0.linked && $0.date <= row.date
                && row.date.timeIntervalSince($0.date) <= 7 * 86400
                && ($0.key == row.key || Parser.normalize($0.memo).contains(row.key))
                && ($0.value == row.value || $0.value == 2 * row.value) && available($0.id) == $0.value
        }
        guard options.count == 1 else { return nil }
        return options.first
    }

    func reviewNote(_ row: Entry) -> String? {
        guard row.kind == .expense, row.move == nil, row.selectable, !row.key.isEmpty, !row.excluded else {
            return nil
        }
        let start = Seoul.month(row.date)
        let past = rows.filter {
            $0.confirmed && $0.kind == .expense && !$0.excluded && $0.date < row.date
                && $0.date >= Seoul.offset(start, -6) && $0.brand == row.brand && $0.method == row.method
        }
        let monthly = past.filter { $0.date >= Seoul.offset(start, -2) }
        if monthly.count == 2, let last = monthly.first,
            Set(monthly.map({ Seoul.month($0.date) })).count == 2,
            monthly.allSatisfy({
                ($0.fixed || $0.category == "구독") && $0.value == last.value && $0.date < start
                    && available($0.id) == $0.value
            }),
            row.value != last.value
        {
            let diff = row.value - last.value
            return "지난 두 달 " + last.value.won + " → " + row.value.won + " · 같은 차이가 12개월 이어지면 연 "
                + abs(diff * 12).won + (diff > 0 ? " 증가" : " 감소")
        }
        guard past.count >= 4 else { return nil }
        let median = past.map(\.value).sorted()[past.count / 2]
        if row.value >= median * 3 && row.value - median >= 30000 {
            return "최근 \(past.count)건의 중간 금액은 \(median.won)이에요. 금액을 한 번 확인해 주세요."
        }
        return nil
    }
}

// Groups are intentionally limited to untouched, distinct sources. No AI result commits a group.
struct NoticeBundle: Equatable, Sendable {
    let primary: Entry
    let others: [Entry]
    var all: [Entry] { [primary] + others }
    var namesMatch: Bool { others.allSatisfy { $0.brand == primary.brand || $0.related(to: primary) } }
    init?(_ first: Entry, visible: [Entry]) {
        guard first.review == .duplicate, let primary = visible.first(where: { $0.id == first.duplicateOf }),
            primary.selectable, primary.kind == .expense, !primary.key.isEmpty
        else { return nil }
        let more = visible.filter { $0.duplicateOf == primary.id }
        let all = [primary] + more
        guard (2...5).contains(all.count), Set(all.map(\.source)).count == all.count,
            all.allSatisfy({ row in
                row.kind == .expense && row.move == nil && row.proposal?.notice != nil
                    && (row.method.isEmpty || primary.method.isEmpty || row.method == primary.method)
                    && row.proposal?.pickedKind == nil && row.proposal?.separateFrom.isEmpty == true
                    && row.memo.isEmpty && row.parts == nil && row.proposal?.optedIn != true
                    && row.correction == nil && row.value == primary.value && row.excluded == primary.excluded
                    && row.fixed == primary.fixed && (row.id == primary.id || row.simpleDuplicate)
                    && abs(row.date.timeIntervalSince(primary.date)) <= 180
            })
        else { return nil }
        self.primary = primary
        self.others = more
    }
}
extension Ledger {
    mutating func confirmBundle(_ bundle: NoticeBundle) throws -> Reversal {
        guard let first = bundle.others.first, NoticeBundle(first, visible: bundle.all) == bundle,
            bundle.all.allSatisfy({ item($0.id) == $0 }),
            Set(rows.filter { !$0.deleted && $0.duplicateOf == bundle.primary.id }.map(\.id))
                == Set(bundle.others.map(\.id))
        else { throw LedgerError.changed }
        var next = self
        for other in bundle.others { _ = try next.swipe(.exclude, row: other, prior: bundle.primary) }
        let action = try next.confirm([bundle.primary])
        let ids = Set(bundle.all.map(\.id))
        self = next
        return Reversal(
            before: bundle.all, after: rows.filter { ids.contains($0.id) }, ruleKey: nil, previousRule: nil,
            corrections: action.corrections)
    }
}
