import Foundation

enum StatementIssue: String, LocalizedError {
    case invalid = "이용일, 가맹점명, 이용금액 열이 있는 UTF-8 CSV나 TSV를 선택해 주세요."
    case size = "5MB 이하, PDF 10쪽 또는 거래 500건 이내로 나눠 주세요."
    case locked = "잠긴 PDF는 읽지 않아요. 거래 내역 캡처를 선택해 주세요."
    case empty = "거래를 읽지 못했어요. 날짜와 사용처, 원화 금액이 보이는 내역을 선택해 주세요."
    var errorDescription: String? { rawValue }
}

struct Statement: Sendable {
    var rows: [Candidate] = []
    var skipped = 0
    static func csv(_ data: Data, prefs: Preferences) throws -> Self {
        guard data.count <= 5_000_000 else { throw StatementIssue.size }
        let utf16 = data.starts(with: [255, 254]) || data.starts(with: [254, 255])
        guard let text = String(data: data, encoding: utf16 ? .utf16 : .utf8) else {
            throw StatementIssue.invalid
        }
        let lines = text.split(whereSeparator: \.isNewline)
        guard let header = lines.first, header.count <= 4096 else { throw StatementIssue.invalid }
        guard lines.count <= 501 else { throw StatementIssue.size }
        let separator: Character = header.contains("\t") ? "\t" : ","
        func split(_ line: Substring) -> [String] {
            guard line.count <= 4096 else { return [] }
            var quoted = false
            var values = [String]()
            var value = ""
            for ch in line {
                if ch == "\"" {
                    quoted.toggle()
                } else if ch == separator && !quoted {
                    values.append(value.trimmingCharacters(in: .whitespaces))
                    value = ""
                } else {
                    value.append(ch)
                }
            }
            return quoted ? [] : values + [value.trimmingCharacters(in: .whitespaces)]
        }
        let columns = split(header).map {
            Parser.normalize($0.replacingOccurrences(of: "\u{feff}", with: ""))
        }
        func index(_ options: [String]) -> Int? { columns.firstIndex(where: options.contains) }
        guard
            let date = index([
                "날짜", "거래일시", "거래일자", "거래일", "이용일", "이용일자", "이용일시", "승인일", "승인일자", "승인일시", "사용일",
            ]),
            let name = index(["가맹점명", "가맹점", "사용처", "이용가맹점", "이용가맹점명", "사용처명"]),
            let amount = index(["이용금액", "승인금액", "금액", "거래금액", "결제금액", "사용금액", "이용금액원", "승인금액원", "금액원"])
        else { throw StatementIssue.invalid }
        let clock = index(["시간", "거래시간", "승인시간", "이용시간", "시각"])
        let type = index(["유형", "구분", "승인구분", "이용구분", "거래유형", "상태"])
        let currency = index(["통화", "통화코드"])
        var result = Self()
        for line in lines.dropFirst() {
            result.skipped += 1
            let f = split(line)
            guard f.count == columns.count else { continue }
            let merchant = f[name]
            let status = type.map { f[$0] } ?? ""
            guard ["KRW", "원", "₩"].contains(currency.map { f[$0].uppercased() } ?? "KRW"),
                ["", "승인", "일시불", "할부", "정상", "결제", "지출", "사용", "매출", "취소", "승인취소", "매출취소", "환불", "부분취소"]
                    .contains(status),
                !merchant.isEmpty, merchant.count <= 36, merchant.contains(where: \.isLetter),
                !["합계", "소계", "총계", "누계", "잔액", "청구금액"].contains(where: merchant.contains),
                merchant.first.map({ !"=+-@".contains($0) }) == true, Parser.safe(merchant) == merchant,
                NoticePreview.redact(merchant) == merchant,
                let m = f[amount].wholeMatch(of: #/([-−]?)₩?\s*(\d{1,3}(?:,\d{3})+|\d+)\s*원?/#),
                let value = Int64(m.2.filter(\.isNumber)), (1...Int64.limit).contains(value)
            else { continue }
            let timestamp = (f[date] + " " + (clock.map { f[$0] } ?? "")).trimmingCharacters(in: .whitespaces)
            guard
                let t = timestamp.wholeMatch(
                    of: #/(\d{4})[.\/-]?(\d{1,2})[.\/-]?(\d{1,2})(?:[ T]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?/#),
                let year = Int(t.1), year >= 2000, let month = Int(t.2), let day = Int(t.3)
            else { continue }
            let components = DateComponents(
                year: year, month: month, day: day, hour: Int(t.4 ?? "0"), minute: Int(t.5 ?? "0"),
                second: Int(t.6 ?? "0"))
            guard components.isValidDate(in: Seoul.calendar), let time = Seoul.calendar.date(from: components)
            else { continue }
            let refund = status.contains("취소") || status == "환불"
            let row = Entry(
                author: prefs.author, date: time, estimated: t.4 == nil, kind: refund ? .refund : .expense,
                amount: value,
                merchant: merchant, category: Parser.classify(merchant, prefs.rules), method: "카드",
                source: "카드 명세서")
            var item = Candidate(row: row, page: 0)
            if !refund && !m.1.isEmpty { item.warnings = ["음수 금액 · 결제 또는 취소 확인"] }
            result.rows.append(item)
            result.skipped -= 1
        }
        guard !result.rows.isEmpty else { throw StatementIssue.empty }
        return result
    }
}

struct StatementReview: Identifiable, Sendable {
    let id = UUID()
    var matched = [Candidate]()
    var pending = [Candidate]()
    var skipped: Int
    // Exact matches are one-to-one. Brand, day or amount alone never suppresses a row.
    init(_ statement: Statement, book: Ledger) {
        skipped = statement.skipped
        let c = Seoul.calendar
        let existing = Dictionary(
            grouping: book.rows.filter { !$0.deleted && !$0.shadow }, by: { c.startOfDay(for: $0.date) })
        let groups = Dictionary(grouping: statement.rows, by: { c.startOfDay(for: $0.row.date) })
        for var item in statement.rows {
            let r = item.row
            let day = c.startOfDay(for: r.date)
            let matches = (existing[day] ?? []).filter {
                $0.kind == r.kind && !$0.key.isEmpty && $0.brand == r.brand
            }
            let close = matches.filter { $0.value == r.value }
            let repeated =
                (groups[day] ?? []).filter {
                    $0.row.brand == r.brand && $0.row.kind == r.kind && $0.row.value == r.value
                }.count > 1
            if item.warnings.isEmpty, r.value > 0, !repeated, close.count == 1, let one = close.first,
                one.confirmed, one.key == r.key,
                one.method == r.method || one.method.isEmpty || r.method.isEmpty,
                !one.estimated, !r.estimated, abs(one.date.timeIntervalSince(r.date)) < 60
            {
                matched.append(item)
            } else {
                if !close.isEmpty {
                    item.warnings.append("같은 날 같은 금액 · 기존 거래 확인")
                } else if matches.count == 1, let other = matches.first {
                    item.warnings.append("같은 날 장부 금액 " + other.value.won + " · 별도 결제인지 확인")
                }
                if repeated { item.warnings.append("내역에 같은 금액이 반복돼요") }
                pending.append(item)
            }
        }
    }
}
