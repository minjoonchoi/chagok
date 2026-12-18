import Foundation

// Use tab-separated word boxes from a synthetic test image, with no Apple SDK dependency.
@main struct ExampleCheck {
    static func main() throws {
        let path = CommandLine.arguments.dropFirst().first ?? "Examples/sample-ledger.tsv"
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
        let tokens = lines.compactMap { line -> CaptureText? in
            let p = line.split(separator: "\t")
            guard p.count == 12, p[0] == "5", let left = Double(p[6]), let top = Double(p[7]),
                let h = Double(p[9]), let c = Double(p[10])
            else { return nil }
            return CaptureText(
                text: String(p[11]), x: left / 1125, y: (top + h / 2) / 1370, height: h / 1370,
                confidence: c / 100)
        }
        let now = ISO8601DateFormatter().date(from: "2026-12-18T00:00:00+09:00")!
        var ledger = Ledger()
        let batch = CaptureParser.parse(
            tokens, profile: .automatic, base: now, page: 1, prefs: ledger.prefs, now: now)
        for item in batch {
            print(
                Seoul.text(item.row.date, "yyyy-MM-dd"), item.row.display, item.row.kind.rawValue,
                item.row.value, item.reason)
        }
        _ = try ledger.proposeCaptures(batch)
        guard ledger.inbox.count == 3, Totals(ledger.rows).spend == 0 else { exit(1) }
        _ = try ledger.confirm(ledger.questions.filter(\.selectable))
        let sum = Totals(ledger.rows)
        print("rows", ledger.rows.count, "income", sum.income, "spend", sum.spend)
        guard ledger.rows.count == 3, sum.income == 960000, sum.spend == 27500,
            ledger.rows.map(\.key) == ["봄식당", "가을마트", "월급"],
            ledger.rows.map(\.category) == ["식비", "장보기", "미분류"],
            ledger.rows.allSatisfy({ Seoul.text($0.date, "yyyy-MM-dd") == "2026-12-16" })
        else { exit(1) }
    }
}
