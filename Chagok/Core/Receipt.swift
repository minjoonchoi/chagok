import Foundation

struct PurchasePart: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var name: String
    var category: String
    var amount: Int64

    static func category(for name: String) -> String {
        let key = Parser.normalize(name)
        let labels = [
            ("육아·돌봄", ["기저귀", "분유", "아기", "유아", "키즈", "물티슈"]),
            (
                "장보기",
                ["과일", "우유", "한우", "쌀", "고기", "식빵", "사과", "두부", "바나나", "계란", "달걀", "배추", "라면", "치즈", "생수"]
            ),
            ("의료", ["의약품", "약품", "밴드", "파스"]),
            ("기타", ["세제", "휴지", "세탁", "샴푸", "치약"]),
        ]
        return labels.first { $0.1.contains(where: key.contains) }?.0 ?? Parser.classify(name, [:])
    }

    // Only take the rightmost line total. Deposits, discounts and unreadable rows
    // must be reviewed. We never generate an amount to make a receipt balance.
    static func read(_ blocks: [CaptureText]) -> [Self] {
        var lines = [[CaptureText]]()
        for token in blocks.sorted(by: { $0.y < $1.y }) {
            if let last = lines.last?.first, abs(last.y - token.y) < min(last.height, token.height) * 0.65 {
                lines[lines.count - 1].append(token)
            } else {
                lines.append([token])
            }
        }
        var output = [Self]()
        for line in lines {
            let raw = line.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ").trimmingCharacters(
                in: .whitespaces)
            guard
                ![
                    "합계", "부가세", "과세", "공급가", "봉사료", "할인", "쿠폰", "포인트", "금액", "승인", "대표", "카드", "사업자", "전화",
                    "고객", "현금", "잔돈", "거스름", "결제", "영수증", "번호", "총액", "면세", "적립", "주소", "받은돈", "거래", "환불",
                ].contains(where: Parser.normalize(raw).contains),
                let match = raw.firstMatch(of: #/^(.+?)\s+₩?\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s*원?$/#),
                let amount = Int64(match.2.filter(\.isNumber)), amount > 0, amount <= .limit
            else { continue }
            let name = String(match.1).replacingOccurrences(
                of: #"\s+[\d,]+\s+\d+\s*$"#, with: "", options: .regularExpression
            )
            .replacingOccurrences(of: #"^[*0-9.\s]+"#, with: "", options: .regularExpression)
            guard name.count <= 36, name.contains(where: \.isLetter), !name.contains("-"),
                Parser.safe(name) == name
            else { continue }
            output.append(Self(name: name, category: category(for: name), amount: amount))
            if output.count >= 100 { break }
        }
        return output
    }
}

extension Entry {
    var validParts: Bool {
        guard let parts else { return true }
        return kind == .expense && !linked && PurchasePart.valid(parts, total: value)
    }
}
extension PurchasePart {
    static func valid(_ parts: [PurchasePart], total: Int64) -> Bool {
        guard (1...100).contains(parts.count), Set(parts.map(\.id)).count == parts.count,
            parts.allSatisfy({
                (1...Int64.limit).contains($0.amount) && categories.contains($0.category)
                    && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 36
                    && NoticePreview.redact($0.name) == $0.name && Parser.safe($0.name) == $0.name
            })
        else { return false }
        return parts.reduce(Int64(0)) { $0 + $1.amount } == total
    }
}
extension Entry {
    func portions(_ parts: [PurchasePart]) -> [Entry] {
        var sums = [String: Int64]()
        for part in parts { sums[part.category, default: 0] += part.amount }
        return sums.keys.sorted().compactMap { key in
            guard let n = sums[key], n > 0 else { return nil }
            var value = self
            value.amount = n
            value.category = key
            value.parts = nil
            return value
        }
    }
}

extension Ledger {
    // A projection only. Keep the parent ID for drill-down and always edit the original.
    func byCategory(_ input: [Entry]) -> [Entry] {
        guard input.contains(where: { $0.parts != nil || $0.original != nil }) else { return input }
        let parents = Dictionary(
            uniqueKeysWithValues: rows.compactMap { row -> (UUID, [PurchasePart])? in
                guard let parts = row.parts, row.confirmed, row.kind == .expense else { return nil }
                return (row.id, parts)
            })
        guard !parents.isEmpty else { return input }
        var remaining = parents
        var refunds = [UUID: [PurchasePart]]()
        let credits = rows.filter { $0.confirmed && $0.kind == .refund }.sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date
        }
        for row in credits {
            guard let id = row.original, var parts = remaining[id] else { continue }
            var left = row.value
            var used = [PurchasePart]()
            for i in parts.indices.reversed() where left > 0 {
                let amount = min(parts[i].amount, left)
                var part = parts[i]
                part.amount = amount
                used.append(part)
                parts[i].amount -= amount
                left -= amount
            }
            remaining[id] = parts
            refunds[row.id] = used
        }
        return input.flatMap { row -> [Entry] in
            if let parts = parents[row.id] ?? refunds[row.id] { return row.portions(parts) }
            return [row]
        }
    }
}
