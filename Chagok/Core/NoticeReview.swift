import Foundation

// Only the version shown on the pending proposal may cross the persistence boundary.
struct NoticePreview: Codable, Equatable, Sendable {
    let title: String
    let subtitle: String
    let body: String

    init(_ notice: Notice) {
        title = Self.redact(notice.title)
        subtitle = Self.redact(notice.subtitle)
        body = Self.redact(notice.body)
    }

    var text: String { [title, subtitle, body].filter { !$0.isEmpty }.joined(separator: "\n") }

    static func redact(_ raw: String) -> String {
        let cleaned = raw.precomposedStringWithCanonicalMapping
            .replacingOccurrences(
                of: #"[\p{Cf}\u0000-\u0008\u000B\u000C\u000E-\u001F]"#, with: "", options: .regularExpression
            )
            .replacingOccurrences(
                of: #"(?i)(?:https?://|www\.)\S+"#, with: "•••", options: .regularExpression
            )
            .replacingOccurrences(
                of: #"(?i)((?:승인|거래|참조|카드|계좌|고객)\s*(?:번호|no\.)\s*[:：]?\s*)[a-z\d*•-]+"#, with: "$1•••",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"((?:잔액|잔고|누적|총사용액|한도|가용금액|이용가능액)[^\d\n]{0,14})[\d,]+\s*원?"#, with: "$1•••",
                options: .regularExpression)
        // Split on explicit prices first so "1234 6500원" retains the payment amount.
        func mask(_ s: Substring) -> String {
            String(s).replacingOccurrences(
                of: #"(?:[\d*•●xX][\s.()\-‐‑–—/·]*){5,}[\d*•●xX]"#, with: "•••", options: .regularExpression)
        }
        var value = ""
        var start = cleaned.startIndex
        for hit in cleaned.matches(of: #/₩\s*[\d,]+|(?:\d{1,3}(?:,\d{3})+|\d+)\s*원/#) {
            value += mask(cleaned[start..<hit.range.lowerBound])
            value += hit.0.filter(\.isNumber).count <= 12 ? String(hit.0) : "•••"
            start = hit.range.upperBound
        }
        value += mask(cleaned[start...])
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// Neither the model input nor its generated response is persisted.
struct ProposalInput: Sendable {
    let id: UUID
    let revision: Int
    let context: String
    let amounts: [Int64]
    let names: [String]

    init?(_ row: Entry, captureLine: String? = nil) {
        guard let draft = row.proposal, draft.personal != true, row.revision == 1, !row.deleted, !row.linked,
            row.review != .duplicate, row.kind == .expense, row.move == nil,
            row.category == "미분류" || row.key.isEmpty || draft.amountChoices != nil || row.needsKindChoice,
            let raw = draft.notice?.text ?? captureLine, !raw.isEmpty, raw.count < 1600
        else { return nil }
        let text = raw.replacingOccurrences(
            of: #"(?i)\bKRW\s*(?=\d)"#, with: "₩", options: .regularExpression
        )
        .replacingOccurrences(of: #"(?i)([\d,]+)\s*KRW\b"#, with: "$1원", options: .regularExpression)
        id = row.id
        revision = row.revision
        let values = draft.amountChoices ?? row.amount.map { [$0] } ?? []
        guard !values.isEmpty else { return nil }
        amounts = values
        // Use indices for money and hide other numbers, including approval references.
        var tagged = ""
        var cursor = text.startIndex
        for hit in text.matches(of: #/(?:\d{1,3}(?:,\d{3})+|\d+)\s*원|₩\s*[\d,]+/#) {
            tagged += text[cursor..<hit.range.lowerBound].replacingOccurrences(
                of: #"\d+"#, with: "•", options: .regularExpression)
            if let amount = Int64(hit.0.filter(\.isNumber)), let index = values.firstIndex(of: amount) {
                tagged += "[금액\(index + 1)]"
            } else {
                tagged += "[기타]"
            }
            cursor = hit.range.upperBound
        }
        tagged += text[cursor...].replacingOccurrences(of: #"\d+"#, with: "•", options: .regularExpression)
        // Never ask the model to reconstruct digits that were masked.
        let candidate = row.merchant
        if !candidate.isEmpty, text.contains(candidate), candidate.count <= 36,
            candidate.contains(where: \.isLetter), !candidate.contains("•"),
            candidate.range(of: #"\d{3,}|번호|인증|계좌|카드"#, options: .regularExpression) == nil
        {
            names = [candidate]
            context =
                tagged + "\n[상호1] "
                + candidate.replacingOccurrences(of: #"\d+"#, with: "•", options: .regularExpression)
        } else {
            names = []
            context = tagged
        }
    }
}

struct ProposalHint: Sendable {
    var merchant = ""
    var category = ""
    var amountIndex = 0
    var nameIndex = 0
    var kind = ""
    var informationOnly = false
}

extension Notice {
    mutating func screen(with hint: ProposalHint?) {
        // Contradictory answers and incomplete output always go to human review.
        informationOnly = hint?.informationOnly == true && hint?.kind == ""
            && hint?.amountIndex == 0 && hint?.nameIndex == 0 && hint?.merchant == ""
    }
}

extension Ledger {
    // The transaction must still be the exact untouched draft used to prompt the model.
    @discardableResult
    mutating func applyHint(_ hint: ProposalHint, to input: ProposalInput) throws -> Bool {
        guard !hint.informationOnly, var row = item(input.id), row.revision == input.revision, row.revision == 1,
            row.proposal != nil, !row.linked, row.review != .duplicate, row.kind == .expense,
            row.move == nil, !Task.isCancelled
        else { return false }
        let old = row
        guard hint.amountIndex >= 0 && hint.amountIndex <= input.amounts.count else { return false }
        if let kind = Kind(rawValue: hint.kind), kind != .settlement, row.needsKindChoice || row.kind != kind
        {
            if !row.needsKindChoice { row.proposal?.warnings.append("거래 구분 확인") }
            row.proposal?.suggestedKind = kind
        } else if !hint.kind.isEmpty && hint.kind != row.kind.rawValue {
            return false
        }
        if let options = row.proposal?.amountChoices, options == input.amounts, hint.amountIndex > 0,
            hint.amountIndex <= options.count, input.context.contains("[금액\(hint.amountIndex)]")
        {
            row.proposal?.suggestedAmount = options[hint.amountIndex - 1]
        }
        guard hint.nameIndex >= 0, hint.nameIndex <= input.names.count else { return false }
        let named = hint.nameIndex > 0
        let name =
            named
            ? input.names[hint.nameIndex - 1] : hint.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid =
            (2...36).contains(name.count) && (named || input.context.contains(name))
            && (named || name.allSatisfy { $0.isLetter || " &·().-".contains($0) })
            && name.contains(where: \.isLetter)
            && !["카드", "승인", "결제", "잔액", "한도", "금액", "이체", "입금", "송금", "알림", "미상", row.source].contains(name)
        let rules = prefs.rules
        if valid && !row.merchant.contains(where: \.isNumber)
            && (row.key.isEmpty || (row.category == "미분류" && row.merchant.contains(name))),
            rules[row.key] == nil
        {
            row.merchant = name
            row.category = Parser.classify(name, rules)
            if row.review == .merchant { row.review = .ready }
        }
        if let rule = rules[row.key] {
            row.category = rule
        } else if valid && name == row.merchant, row.category == "미분류", categories.contains(hint.category) {
            row.category = hint.category
        }
        if row.merchant != old.merchant || row.category != old.category {
            personalize(&row)
        }
        guard row != old else { return false }
        row.proposal?.assisted = true
        if let other = conflict(row) {
            row.review = .duplicate
            row.duplicateOf = other.id
        }
        try put(row)
        return true
    }

    mutating func pickAmount(_ amount: Int64, for snapshot: Entry) throws -> Reversal {
        guard var row = item(snapshot.id), row.revision == snapshot.revision, !row.linked,
            row.proposal?.amountChoices?.contains(amount) == true, row.review == .amount,
            amount > 0 && amount <= .limit
        else { throw LedgerError.changed }
        row.amount = amount
        row.proposal?.amountChoices = nil
        row.proposal?.suggestedAmount = nil
        row.proposal?.warnings.removeAll { $0 == "금액 후보 여러 개" }
        if row.kind == .refund {
            row.review = .refund
            suggestRefund(&row)
        } else if row.kind == .expense && row.key.isEmpty {
            row.review = .merchant
        } else if row.proposal?.pickedKind == nil && row.move != nil {
            row.review = row.move?.incoming == true ? .incoming : .transfer
        } else {
            row.review = .ready
        }
        if let other = conflict(row) {
            row.review = .duplicate
            row.duplicateOf = other.id
        }
        return try edit(row)
    }
}

// Keep retry bookkeeping in memory. Failed requests yield to untouched candidates.
struct RetryRotation: Sendable {
    private var attempted = Set<UUID>()
    mutating func next(_ rows: [Entry], limit: Int = 12) -> [ProposalInput] {
        let available = rows.compactMap { ProposalInput($0) }
        attempted.formIntersection(available.map(\.id))
        if attempted.count == available.count { attempted.removeAll() }
        let batch = available.reversed().filter { !attempted.contains($0.id) }.prefix(max(0, limit))
        attempted.formUnion(batch.map(\.id))
        return Array(batch)
    }
}
