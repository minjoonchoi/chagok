import Foundation

struct MonthlyReview: Sendable, Equatable {
    let count: Int
    let weekend: Int64
    let mean: Int64?
    let variable: Int64
    let typical: Int64?
    let lines: [String]
    let pending: Int64
    let remainingDays: Int
    let pace: Int64?
    let spend: Int64
    let change: String?
    let scene: String

    init(_ book: Ledger, month: Date, filter: Filter, now: Date) {
        let c = Seoul.calendar
        let start = Seoul.month(month)
        let current = start == Seoul.month(now)
        let day = c.component(.day, from: now)
        let all = book.list(month, filter, now: now, analysis: true)
        let costs = all.filter { $0.kind == .expense }
        let actual = Totals(all, include: true).spend
        spend = actual
        count = costs.count
        weekend = Totals(all.filter { c.isDateInWeekend($0.date) }, include: true).spend
        mean = costs.isEmpty ? nil : costs.reduce(0) { $0 + $1.value } / Int64(costs.count)
        variable = Totals(all.filter { !$0.fixed }, include: true).spend
        let past = (1...3).map { book.list(Seoul.offset(start, -$0), filter, now: now, analysis: true) }
        let old = past[0].filter { !current || c.component(.day, from: $0.date) <= day }
        let prior = old.filter { $0.kind == .expense }
        let amounts = past.filter { $0.contains(where: { $0.kind == .expense }) }.map {
            Totals($0, include: true).spend
        }
        let baseline = amounts.count >= 2 ? amounts.reduce(0, +) / Int64(amounts.count) : nil
        typical =
            current && !filter.active && (baseline ?? 0) > 0 && (baseline ?? 0) <= Int64.limit
            ? baseline : nil
        let days = c.range(of: .day, in: .month, for: start)?.count ?? 30
        remainingDays = current ? days - day : 0
        pending =
            filter.active
            ? 0 : BudgetPlan(book, month: month, now: now, includeWithoutLimit: true)?.reserved ?? 0
        let activeDays = Set(costs.filter { !$0.fixed }.map { c.startOfDay(for: $0.date) })
        pace =
            current && !filter.active && day >= 7 && activeDays.count >= 3
            ? max(0, variable) / Int64(day) : nil
        let delta = actual - Totals(old, include: true).spend
        var facts = [String]()
        if costs.isEmpty && actual < 0 {
            facts.append("선택한 기간에는 환불만 " + abs(actual).won + " 있어요.")
        } else if costs.isEmpty {
            facts.append("결제를 확정하면 차곡이가 흐름을 살펴볼게요.")
        } else if prior.isEmpty {
            facts.append("지금까지 \(costs.count)건을 정리했어요. 비교할 기록을 모으고 있어요.")
        } else {
            let reference = current ? "지난달 같은 기간" : "이전 달"
            facts.append(
                delta == 0
                    ? "\(reference)과 같은 금액을 썼어요."
                    : "\(reference)보다 " + abs(delta).won + (delta > 0 ? " 더 썼어요." : " 덜 썼어요."))
            let diff = costs.count - prior.count
            if diff != 0 {
                facts.append("\(reference)보다 결제가 \(abs(diff))번 " + (diff > 0 ? "늘었어요." : "줄었어요."))
            }
            let oldWeekend = Totals(old.filter { c.isDateInWeekend($0.date) }, include: true).spend
            let weekendChange = weekend - oldWeekend
            if weekendChange != 0 {
                facts.append(
                    "주말에 쓴 돈이 \(reference)보다 " + abs(weekendChange).won
                        + (weekendChange > 0 ? " 늘었어요." : " 줄었어요."))
            }
            if !filter.active {
                let recent = Set(prior.filter { $0.fixed }.map(\.brand))
                let extra = Set(costs.filter { $0.fixed && !$0.key.isEmpty }.map(\.brand)).subtracting(recent)
                if let first = extra.sorted().first { facts.append("\(reference)에 없던 고정비가 있어요. " + first) }
            }
        }
        lines = facts
        scene =
            costs.isEmpty || prior.isEmpty
            ? "기록을 모으는 중" : delta == 0 ? "비슷한 지출" : delta > 0 ? "더 썼어요" : "덜 썼어요"
        if let row = costs.first(where: { $0.fixed || $0.category == "구독" }),
            let old = prior.first(where: {
                $0.brand == row.brand && $0.method == row.method && $0.value != row.value
            }),
            costs.filter({ $0.brand == row.brand }).count == 1,
            prior.filter({ $0.brand == row.brand }).count == 1
        {
            change = row.display + " · " + old.value.won + " → " + row.value.won
        } else {
            change = nil
        }
    }

    func project(daily: Int64) -> Int64? {
        guard pace != nil, daily >= 0, daily <= Int64.limit else { return nil }
        return spend + pending + Int64(remainingDays) * daily
    }
}
