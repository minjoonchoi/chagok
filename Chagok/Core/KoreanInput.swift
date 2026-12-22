import Foundation

/// Only names copied from the input and a known category can reach an editor.
struct TextChoice: Sendable {
    let merchant: String
    let category: String
    func verified(in text: String) -> Self? {
        guard
            merchant.isEmpty
                || ((2...36).contains(merchant.count) && text.contains(merchant)
                    && merchant.contains(where: \.isLetter)
                    && merchant.allSatisfy({ $0.isLetter || " -·".contains($0) }))
        else { return nil }
        return Self(merchant: merchant, category: categories.contains(category) ? category : "미분류")
    }
}

enum KoreanInput {
    static func safe(_ text: String) -> Bool {
        (1...150).contains(text.count)
            && text.range(
                of: #"(?i)계좌번호|승인번호|인증|비밀번호|OTP|https?://|[0-9]{2,}-[0-9]{2,}"#, options: .regularExpression)
                == nil
    }
    static func money(_ input: String) -> (Int64, String)? {
        let matches = input.matches(of: #/([0-9][0-9,]*)\s*(천|만)?\s*원/#)
        guard input.range(of: #"(?:^|\s)[−-]\s*\d|\d\s*\.\s*\d"#, options: .regularExpression) == nil,
            matches.count == 1, let hit = matches.first, let number = Int64(hit.1.filter(\.isNumber)),
            number > 0,
            !hit.1.contains(",") || hit.1.wholeMatch(of: #/[0-9]{1,3}(,[0-9]{3})+/#) != nil
        else { return nil }
        let scale: Int64 = hit.2 == "천" ? 1000 : hit.2 == "만" ? 10000 : 1
        var rest = input
        rest.replaceSubrange(hit.range, with: " ")
        guard number <= Int64.limit / scale, !rest.contains(where: \.isNumber) else { return nil }
        return (number * scale, rest)
    }
    static func draft(_ text: String, now: Date, rules: [String: String], hint: TextChoice? = nil) -> Entry? {
        guard safe(text), let (amount, tail) = money(text),
            tail.range(
                of: "내일|모레|주말|지난|월요일|화요일|수요일|목요일|금요일|토요일|일요일|환불|취소|이체|정산|송금|예정|거절",
                options: .regularExpression) == nil
        else { return nil }
        let offset = tail.contains("그제") || tail.contains("그저께") ? -2 : (tail.contains("어제") ? -1 : 0)
        guard let date = Seoul.calendar.date(byAdding: .day, value: offset, to: now) else { return nil }
        let income = tail.contains("수입") || tail.contains("입금")
        let method = ["현금", "체크카드", "신용카드", "카드"].first(where: tail.contains) ?? ""
        let meal = ["점심", "저녁", "아침", "외식"].contains(where: tail.contains)
        let raw = tail.replacingOccurrences(
            of: #"그저께|그제|어제|오늘|아침|점심|저녁|외식|현금|체크카드|신용카드|카드|결제|지출|사용|수입|입금|에서\s|했어요"#, with: " ",
            options: .regularExpression
        )
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let choice = hint?.verified(in: raw)
        let merchant = Parser.safe(choice.flatMap { $0.merchant.isEmpty ? nil : $0.merchant } ?? raw)
        guard merchant.count <= 36 else { return nil }
        var category = Parser.classify(merchant, rules)
        if category == "미분류", rules[Parser.normalize(merchant)] == nil {
            category = meal ? "식비" : choice?.category ?? "미분류"
        }
        return Entry(
            author: UUID(), date: date, estimated: true, kind: income ? .income : .expense, amount: amount,
            merchant: merchant, category: category, method: method)
    }

    struct Search: Equatable, Sendable {
        var month: Date
        var filter: Filter
    }
    static func search(_ text: String, month: Date, now: Date, hint: TextChoice? = nil) -> Search? {
        guard safe(text) else { return nil }
        let q = Parser.normalize(text)
        var m = month
        var f = Filter()
        if q.contains("지난달") || q.contains("저번달") {
            m = Seoul.offset(Seoul.month(now), -1)
        } else if q.contains("이번달") || q.contains("요즘") {
            m = Seoul.month(now)
        } else if let target = q.firstMatch(of: #/(\d{1,2})월/#), let n = Int(target.1), (1...12).contains(n) {
            m = Seoul.offset(Seoul.month(month), n - Seoul.calendar.component(.month, from: month))
        }
        f.weekendOnly = q.contains("주말")
        f.deliveryOnly = q.contains("배달")
        if q.contains("고정비") { f.fixed = true } else if q.contains("변동비") { f.fixed = false }
        if q.contains("제외만") || q.contains("제외한거래") {
            f.excluded = true
        } else if q.contains("제외") || q.contains("빼고") {
            f.excluded = false
        }
        if q.contains("식대제외") || q.contains("식대빼고") { f.omitMealAllowance = true }
        if let (value, _) = money(
            text.replacingOccurrences(of: #"\d{1,2}월"#, with: "", options: .regularExpression))
        {
            if q.contains("미만") {
                f.maximum = value - 1
            } else if q.contains("이하") {
                f.maximum = value
            } else if q.contains("넘") || q.contains("초과") || q.contains("보다많") {
                f.minimum = value + 1
            } else if q.contains("이상") {
                f.minimum = value
            } else {
                f.minimum = value
                f.maximum = value
            }
        } else if text.contains(where: \.isNumber) && text.contains("원") {
            return nil
        }
        if let kind = Kind.allCases.first(where: { q.contains($0.rawValue) }) {
            f.kind = kind
        } else if q.contains("쓴") || q.contains("썼") || q.contains("얼마") || q.contains("어디에많이") {
            f.spendingOnly = true
        }
        let name = text.replacingOccurrences(
            of:
                #"이번\s*달|지난\s*달|저번\s*달|\d{1,2}월|요즘|주말에?|평소|[\d,]+\s*(천|만)?\s*원|넘게|초과|이상|이하|미만|언제|어디에|돈을|많이|쓴|썼\S*|써\S*|얼마\S*|결제\S*|거래|내역|보여\S*|고정비|변동비|통계|(?:회사\s*)?식대\s*(?:제외하고|빼고)|제외\S*|지출|수입|환불|이체|정산|배달비?|[?？]"#,
            with: " ", options: .regularExpression
        )
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let choice = hint?.verified(in: name)
        if let cat = categories.first(where: { Parser.normalize(name).contains(Parser.normalize($0)) }) {
            f.category = cat
            f.query = name.replacingOccurrences(of: cat, with: "").trimmingCharacters(in: .whitespaces)
        } else if name == "외식" || name == "밥값" {
            f.category = "식비"
        } else if let choice, !choice.merchant.isEmpty {
            f.query = choice.merchant
        } else if let choice, choice.category != "미분류" {
            f.category = choice.category
        } else {
            f.query = name
        }
        guard f.active || m != month else { return nil }
        return Search(month: m, filter: f)
    }
}

extension Filter {
    var labels: [String] {
        var values = [String]()
        if weekendOnly { values.append("주말") }
        if deliveryOnly { values.append("배달") }
        if omitMealAllowance { values.append("식대 숨기기") }
        if let fixed { values.append(fixed ? "고정비" : "변동비") }
        if let minimum { values.append(minimum.won + " 이상") }
        if let maximum { values.append(maximum.won + " 이하") }
        if let kind { values.append(kind.rawValue) }
        if let category { values.append(category) }
        if spendingOnly { values.append("지출·환불") }
        if let excluded { values.append(excluded ? "합계에서 뺀 거래만" : "합계에 넣은 거래만") }
        return values
    }
}
