import Foundation

// Presence of this value keeps a row local even after all fields are ready.
struct Proposal: Codable, Equatable, Sendable {
    var page: Int?
    var notice: NoticePreview?
    var amountChoices: [Int64]?
    var suggestedAmount: Int64?
    var suggestedKind: Kind?
    var assisted: Bool?
    var initialKind: Kind?
    var initialMerchant: String?
    var initialCategory: String?
    var initialExcluded: Bool?
    var optedIn: Bool?
    var personal: Bool?
    var imageY: Double?
    var pickedKind: Kind?
    var warnings: [String] = []
    var separateFrom: Set<UUID> = []
}
extension Entry {
    var selectable: Bool {
        proposal != nil && !deleted && !shadow && review == .ready && duplicateOf == nil
            && proposal?.warnings.isEmpty == true && value > 0 && value <= .limit
            && (kind != .refund || original != nil)
    }
    var proposalContext: String {
        let photo = proposal?.page.map { source == "카드 명세서 PDF" ? " · \($0)쪽" : " · 사진 \($0)" } ?? ""
        return source + photo + " · " + Seoul.text(date, dayOnly ? "yyyy.M.d" : "yyyy.M.d HH:mm")
            + (estimated && !dayOnly ? "경" : "")
    }
}

extension Ledger {
    // Call once, inside Store.update. Discard image bytes and recognition text after parsing.
    mutating func proposeCaptures(_ batch: [Candidate]) throws -> Set<UUID> {
        var next = self
        var ids = Set<UUID>()
        for candidate in batch {
            var row = candidate.row
            guard ids.insert(row.id).inserted, !next.rows.contains(where: { $0.id == row.id }) else {
                throw LedgerError.changed
            }
            row.proposal = Proposal(
                page: candidate.page > 0 ? candidate.page : nil, amountChoices: candidate.choices,
                warnings: candidate.warnings.filter { $0 != "송금 용도 확인" })
            row.proposal?.imageY = candidate.imageY
            next.personalize(&row)
            if row.amount == nil {
                row.review = .amount
            } else if let prior = next.rows.first(where: { Self.overlap(row, $0) && $0.review != .duplicate })
            {
                row.review = .duplicate
                row.duplicateOf = prior.id
            } else if row.kind == .refund {
                row.review = .refund
                next.suggestRefund(&row)
            } else if row.key.isEmpty {
                row.review = .merchant
            }
            try next.put(row)
            next.discover(row)
        }
        for id in ids { try next.autoPair(id) }
        self = next
        return ids
    }
    func suggestRefund(_ row: inout Entry) {
        guard row.review == .refund, !row.key.isEmpty, row.value > 0 else { return }
        let matches = rows.filter {
            $0.confirmed && $0.kind == .expense && $0.date <= row.date && $0.key == row.key
                && available($0.id) >= row.value
        }
        if matches.count == 1 {
            row.original = matches[0].id
            row.category = matches[0].category
            row.excluded = matches[0].excluded
            row.review = .ready
        }
    }

    func conflict(_ row: Entry) -> Entry? {
        guard !row.linked else { return nil }
        return rows.first { other in
            guard !other.deleted, other.id != row.id, other.review != .duplicate,
                other.duplicateOf != row.id, row.proposal?.separateFrom.contains(other.id) != true,
                other.proposal?.separateFrom.contains(row.id) != true,
                other.distinctFrom?.contains(row.id) != true, row.distinctFrom?.contains(other.id) != true
            else { return false }
            if row.proposal?.page != nil || other.proposal?.page != nil || row.source.hasPrefix("카드 명세서")
                || other.source.hasPrefix("카드 명세서")
            {
                return Self.overlap(row, other)
            }
            return Self.possibleDuplicate(row, other)
        }
    }
    // If another screen added a payment during review, make the conflict actionable.
    mutating func recheck(_ ids: Set<UUID>) throws {
        for var row in questions where ids.contains(row.id) && row.selectable {
            if let prior = conflict(row) {
                row.duplicateOf = prior.id
                row.review = .duplicate
                try put(row)
            }
        }
    }

    // A review session admits the original batch and existing transfer partners only.
    func reviewScope(_ batch: Set<UUID>?) -> Set<UUID> {
        guard let batch else { return Set(inbox.map(\.id)) }
        var ids = batch
        for row in inbox where batch.contains(row.id) {
            if let counterpart = partner(row) ?? uniquePartner(row) { ids.insert(counterpart.id) }
        }
        return ids
    }
    func reviewItems(_ scope: Set<UUID>) -> [Entry] {
        questions.filter { row in
            guard scope.contains(row.id) else { return false }
            if let other = partner(row) { return scope.contains(other.id) }
            return true
        }.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
    }
    // Re-read the exact displayed revisions. A late notification is never silently included.
    mutating func confirm(_ selection: [Entry]) throws -> Reversal {
        guard !selection.isEmpty else { throw CaptureError.review }
        var next = self
        var before = [Entry]()
        var ids = Set<UUID>()
        for snapshot in selection {
            guard let row = item(snapshot.id), row.revision == snapshot.revision, row.selectable,
                ids.insert(row.id).inserted
            else { throw LedgerError.changed }
            if conflict(row) != nil { throw CaptureError.changed }
            before.append(row)
            if row.linked {
                guard let second = partner(row), second.shadow, second.proposal != nil,
                    second.review == .ready, second.value == row.value, ids.insert(second.id).inserted
                else { throw LedgerError.changed }
                before.append(second)
            }
        }
        var learned: [String: Correction] = [:]
        for var row in before {
            if row.proposal?.optedIn == true, let rule = row.correction {
                if let other = learned[rule.key], other != rule { throw LedgerError.conflictingRules }
                learned[rule.key] = rule
            }
            if let separate = row.proposal?.separateFrom, !separate.isEmpty {
                row.distinctFrom = (row.distinctFrom ?? []).union(separate)
            }
            row.wasCorrected =
                row.correction != nil && row.proposal?.initialMerchant == row.merchant ? true : nil
            row.proposal = nil
            try next.put(row, linking: true)
        }
        let changes = learned.map {
            RuleChange(key: $0.key, before: prefs.corrections?[$0.key], after: $0.value)
        }
        if !learned.isEmpty {
            next.prefs.corrections = (prefs.corrections ?? [:]).merging(learned) { _, new in new }
        }
        self = next
        return Reversal(
            before: before, after: before.compactMap { item($0.id) }, ruleKey: nil, previousRule: nil,
            corrections: changes)
    }

    // Resolution and editing never authorize publication.
    mutating func revise(_ changed: Entry, remember: Bool? = nil) throws -> Reversal {
        guard let old = item(changed.id), !old.confirmed, !old.linked else { throw LedgerError.changed }
        // An editor opened before the first AI result wins over that result, never another user's edit.
        let onlyHint =
            changed.revision == 1 && old.revision == 2 && old.proposal?.assisted == true
            && old.review != .duplicate && changed.proposal?.assisted != true
        guard old.revision == changed.revision || onlyHint else {
            throw LedgerError.changed
        }
        var row = changed
        row.revision = old.revision
        row.proposal = old.proposal ?? Proposal()
        row.proposal?.assisted = nil
        if let remember { row.proposal?.optedIn = remember ? true : nil }
        if row.correction == nil { row.proposal?.optedIn = nil }
        if let id = old.duplicateOf, row.duplicateOf == nil { row.proposal?.separateFrom.insert(id) }
        if !row.deleted && row.review == .ready {
            row.proposal?.warnings = []
            row.proposal?.amountChoices = nil
            row.proposal?.suggestedAmount = nil
            row.proposal?.suggestedKind = nil
            if row.kind != .refund { row.original = nil }
            if let prior = conflict(row) {
                row.review = .duplicate
                row.duplicateOf = prior.id
            }
        }
        return try edit(row)
    }
}

struct SpendingQuiz: Equatable {
    let options: [String]
    let counts: [String: Int]
    init?(_ rows: [Entry], includeExcluded: Bool = false) {
        let valid = rows.filter {
            $0.confirmed && $0.kind == .expense && (!$0.excluded || includeExcluded) && $0.category != "미분류"
        }
        let groups = Dictionary(grouping: valid, by: \.category).mapValues(\.count)
        let sorted = groups.keys.sorted {
            groups[$0, default: 0] > groups[$1, default: 0] || (groups[$0] == groups[$1] && $0 < $1)
        }
        guard let first = sorted.first, let second = sorted.first(where: { groups[$0] != groups[first] })
        else { return nil }
        counts = groups
        options = [first, second].sorted()
    }
    func correct(_ choice: String) -> Bool {
        options.contains(choice) && counts[choice] == counts.values.max()
    }
}

extension Ledger {
    mutating func classifyProposals(_ selection: [Entry], as category: String) throws -> Reversal {
        guard categories.contains(category), !selection.isEmpty else { throw CaptureError.review }
        var next = self
        var before = [Entry]()
        for snapshot in selection {
            guard var row = next.item(snapshot.id), row.revision == snapshot.revision,
                row.selectable, row.kind == .expense, row.parts == nil, !row.linked
            else { throw LedgerError.changed }
            before.append(row)
            row.category = category
            try next.put(row)
        }
        self = next
        return Reversal(
            before: before, after: before.compactMap { item($0.id) }, ruleKey: nil, previousRule: nil)
    }
}

extension Entry {
    // An inferred bank direction is a question until the user chooses a purpose.
    var needsKindChoice: Bool {
        review == .incoming || review == .transfer
            || proposal?.warnings.contains(where: Self.kindWarnings.contains) == true
            || (review == .duplicate && move != nil && proposal?.pickedKind == nil)
    }
    static let kindWarnings: Set<String> = ["수입·지출 확인", "거래 구분 확인", "송금 용도 확인"]
}

extension Ledger {
    func suggestedOriginal(for proposal: Entry) -> Entry? {
        var draft = proposal
        draft.review = .refund
        draft.original = nil
        suggestRefund(&draft)
        return item(draft.original)
    }

    // Picking a preset only resolves the type. Keep unrelated OCR warnings and duplicate decisions.
    mutating func pickKind(_ kind: Kind, for snapshot: Entry, original: Entry? = nil) throws -> Reversal {
        guard var row = item(snapshot.id), row.revision == snapshot.revision,
            !row.confirmed, !row.linked, uniquePartner(row) == nil
        else { throw LedgerError.changed }

        if row.proposal == nil { row.proposal = Proposal() }
        row.proposal?.pickedKind = kind
        row.proposal?.suggestedKind = nil
        row.proposal?.warnings.removeAll(where: Entry.kindWarnings.contains)
        row.kind = kind
        row.original = nil
        if kind == .refund && row.value > 0 {
            guard let original, let expense = item(original.id), expense.revision == original.revision,
                expense.confirmed, expense.kind == .expense, expense.date <= row.date,
                available(expense.id) >= row.value
            else { throw LedgerError.refund }
            // The full refund inherits its parent's fields on confirmation. Never overwrite
            // the draft's own category, merchant or exclusion flag when toggling presets.
            row.original = expense.id
        }

        if let other = item(row.duplicateOf) ?? conflict(row) {
            row.review = .duplicate
            row.duplicateOf = other.id
        } else {
            row.duplicateOf = nil
            if row.value <= 0 || row.value > .limit {
                row.review = .amount
            } else if kind == .expense && row.key.isEmpty {
                row.review = .merchant
            } else {
                row.review = .ready
            }
        }
        return try edit(row)
    }
}

// Decide on release, never on velocity or on the first threshold crossing.
enum ProposalSwipe: Equatable, Sendable {
    case exclude, confirm
    static let threshold = 88.0
    static func direction(x: Double, y: Double) -> ProposalSwipe? {
        guard abs(x) >= threshold, abs(x) > abs(y) * 1.4 else { return nil }
        return x < 0 ? .exclude : .confirm
    }
}

extension Entry {
    var simpleDuplicate: Bool {
        review == .duplicate && duplicateOf != nil
            && ((kind == .expense && move == nil) || proposal?.pickedKind == kind)
            && (kind != .refund || original != nil)
            && proposal?.warnings.isEmpty == true && !key.isEmpty && value > 0 && value <= .limit
    }
}

extension Ledger {
    // A decision applies to the displayed row only. Undo restores the original duplicate question.
    mutating func swipe(_ decision: ProposalSwipe, row: Entry, prior: Entry?) throws -> Reversal {
        guard let current = item(row.id), current.revision == row.revision, !current.confirmed,
            !current.shadow
        else { throw LedgerError.changed }
        if current.review == .duplicate {
            guard let prior, prior.id == current.duplicateOf, item(prior.id)?.revision == prior.revision
            else { throw LedgerError.changed }
        }
        switch decision {
        case .exclude:
            guard !current.linked, uniquePartner(current) == nil else { throw LedgerError.changed }
            var removed = current
            removed.deleted = true
            return try revise(removed)
        case .confirm:
            if current.selectable { return try confirm([current]) }
            guard current.simpleDuplicate else { throw CaptureError.review }
            var next = self
            var separate = current
            separate.review = .ready
            separate.duplicateOf = nil
            _ = try next.revise(separate)
            guard let reviewed = next.item(current.id), reviewed.selectable else {
                throw CaptureError.changed
            }
            let action = try next.confirm([reviewed])
            self = next
            return Reversal(
                before: [current], after: action.after, ruleKey: nil, previousRule: nil,
                corrections: action.corrections)
        }
    }
}
