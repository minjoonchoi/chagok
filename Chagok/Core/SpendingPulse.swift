import Foundation

struct SpendingPulse: Equatable {
    enum Mood: String, Sendable {
        case learning, saving, steady, watching
    }
    struct Sample: Equatable {
        let month: Date
        let spend: Int64
    }
    let totals: Totals
    let samples: [Sample]
    let spent: Bool
    let count: Int
    let untilDay: Int?
    let filtered: Bool
    var average: Int64? {
        guard samples.count >= 2 else { return nil }
        let mean = Double(samples.reduce(Int64(0)) { $0 + $1.spend }) / Double(samples.count)
        return mean.rounded() >= 1 ? Int64(mean.rounded()) : nil
    }
    var delta: Int64? {
        guard spent, let average else { return nil }
        return totals.spend - average
    }
    var percent: Int? {
        guard let delta, let average else { return nil }
        let n = (Double(delta) / Double(average) * 100).rounded()
        return abs(n) >= 1 && abs(n) <= 999 ? Int(n) : nil
    }
    var mood: Mood {
        guard let delta else { return .learning }
        if delta > 0 || (!filtered && totals.income > 0 && totals.net < 0) { return .watching }
        if delta < 0 && !filtered && totals.income > 0 && totals.net > 0 && totals.spend >= 0 {
            return .saving
        }
        return .steady
    }
    var period: String {
        untilDay.map { "1~\($0)일" } ?? "한 달 전체"
    }
    var comparison: String {
        guard let delta else {
            if !spent { return count == 0 ? "첫 지출 기록을 기다려요" : "지출 기록을 기다려요" }
            if samples.count >= 2 { return "평균을 내기엔 환불이 많아요" }
            return "평소 지출을 알아가는 중이에요"
        }
        if delta == 0 { return "평균과 같은 금액을 썼어요" }
        return "평균보다 " + abs(delta).won + (delta > 0 ? " 더 썼어요" : " 덜 썼어요")
    }
    var basis: String {
        if delta == nil {
            if !spent { return "확정한 지출이 있으면 비교해요" }
            if samples.count >= 2 { return "비교 기간에는 쓴 돈보다 환불받은 돈이 많거나 같아요" }
            return "\(samples.count)개월 기록 · 2개월부터 비교해요"
        }
        return (samples.count == 3 ? "최근 3개월 평균" : "기록한 2개월 평균") + " · \(period)"
    }
    var balance: String {
        guard totals.income > 0 else { return "아직 들어온 돈을 기록하지 않았어요" }
        if totals.net == 0 { return "들어온 돈과 쓴 돈이 같아요" }
        return totals.net > 0 ? "쓰고 \(totals.net.won) 남았어요" : "들어온 돈보다 \((-totals.net).won) 더 썼어요"
    }
    var explanation: String {
        let ledger = filtered ? "선택한 조건에 맞는 거래만 비교했어요." : "들어온 돈에서 쓴 돈을 빼면 남은 돈이에요. 실제 계좌 잔액이나 저축액과 다를 수 있어요."
        return
            "직전 3개월 중 \(period)에 지출 기록이 있는 달만 비교해요. 최소 2개월이 필요해요. 환불은 돌려받은 날에 빼고, 기록이 없는 달은 0원으로 계산하지 않아요. 빠진 거래가 있으면 평균이 달라질 수 있어요. "
            + ledger
    }
}
extension Ledger {
    func pulse(_ month: Date, _ filter: Filter = Filter(), now: Date = Date()) -> SpendingPulse {
        let start = Seoul.month(month)
        let day = start == Seoul.month(now) ? Seoul.calendar.component(.day, from: now) : nil
        let current = list(month, filter, now: now, analysis: true)
        let samples: [SpendingPulse.Sample] = (1...3).compactMap { n in
            let date = Seoul.offset(month, -n)
            let period = list(date, filter, now: now, analysis: true).filter { row in
                guard let day else { return true }
                return Seoul.calendar.component(.day, from: row.date) <= day
            }
            guard period.contains(where: { $0.kind == .expense }) else { return nil }
            return SpendingPulse.Sample(
                month: date, spend: Totals(period, include: filter.includeExcluded).spend)
        }
        return SpendingPulse(
            totals: Totals(current, include: filter.includeExcluded), samples: samples,
            spent: current.contains { $0.kind == .expense },
            count: current.filter { [Kind.expense, .refund, .income].contains($0.kind) }.count,
            untilDay: day, filtered: filter.active)
    }
}

// The model can select a highlight, never supply a number, a verdict, or financial advice.
struct SpendingHighlight: Equatable, Sendable {
    let category: String
    let delta: Int64
    let period: String

    var sentence: String {
        category + "에 쓴 돈이 " + period + "보다 " + abs(delta).won + (delta > 0 ? " 늘었어요." : " 줄었어요.")
    }

    static func candidates(_ book: Ledger, month: Date, filter: Filter, now: Date) -> [Self] {
        let start = Seoul.month(month)
        guard start <= now else { return [] }
        let previous = Seoul.offset(start, -1)
        let current = start == Seoul.month(now)
        let day = Seoul.calendar.component(.day, from: now)
        let comparison = current ? "지난달 같은 기간" : Seoul.text(previous, "M월")
        func sums(_ date: Date) -> [String: Int64] {
            let rows = book.byCategory(book.list(date, filter, now: now, analysis: true)).filter {
                ($0.kind == .expense || $0.kind == .refund) && categories.contains($0.category)
                    && $0.category != "미분류" && (!current || Seoul.calendar.component(.day, from: $0.date) <= day)
            }
            return Dictionary(grouping: rows, by: \.category).mapValues { Totals($0, include: true).spend }
        }
        let baseline = sums(previous)
        var facts = [Self]()
        for (label, amount) in sums(start) {
            guard let old = baseline[label], amount != old else { continue }
            facts.append(Self(category: label, delta: amount - old, period: comparison))
        }
        return facts.sorted {
            abs($0.delta) == abs($1.delta) ? $0.category < $1.category : abs($0.delta) > abs($1.delta)
        }
    }
}
