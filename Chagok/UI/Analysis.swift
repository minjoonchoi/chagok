import Charts
import SwiftUI

private struct Breakdown: Identifiable {
    let title: String
    let date: Date
    let filter: Filter
    let totals: Totals
    var id: String { title }
}

struct AnalysisView: View {
    @Environment(\.chagokTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size
    @Environment(Wallet.self) private var state
    @State private var question = ""
    @State private var highlight: SpendingHighlight?
    var body: some View {
        @Bindable var model = state
        let filter = state.analysis
        let insight = state.book.pulse(state.month, filter, now: state.clock)
        let comparison = state.book.comparison(state.month, filter, now: state.clock)
        let data = groups(filter, byShop: false)
        let shops = groups(filter, byShop: true)
        let facts = SpendingHighlight.candidates(
            state.book, month: state.month, filter: filter, now: state.clock)
        let selected = highlight.flatMap { facts.contains($0) ? $0 : nil }
        List {
            if !question.isEmpty { CategoryAnswerView(question: question) }
            PulseView(pulse: insight, previous: comparison)
            if !filter.active, let plan = BudgetPlan(state.book, month: state.month, now: state.clock) {
                DisclosureGroup {
                    LabeledContent("남은 예산", value: plan.balance.won)
                    ForEach(plan.pending, id: \.name) { payment in
                        LabeledContent(payment.name, value: payment.amount.won)
                    }
                    Text("지난 두 달 동안 같은 금액을 낸 고정비 중 이번 달에 아직 안 낸 것으로 보이는 금액을 미리 뺐어요. 쓴 돈에는 넣지 않았어요.")
                        .font(.caption).foregroundStyle(.secondary)
                } label: {
                    VStack(alignment: .leading) {
                        Text(
                            plan.spendable < 0
                                ? "예산보다 " + abs(plan.spendable).won + " 더 필요해요"
                                : "오늘부터 하루 " + plan.daily.won + "씩 쓸 수 있어요")
                        Text("남은 " + String(plan.days) + "일 · 앞으로 낼 고정비 " + plan.reserved.won)
                            .font(.footnote).foregroundStyle(.secondary)
                    }.monospacedDigit()
                }
            }
            if filter.active {
                Button {
                    state.analysis = Filter()
                } label: {
                    let kind = filter.fixed.map { $0 ? "고정비" : "변동비" } ?? "전체"
                    Label(
                        kind + (filter.includeExcluded ? " · 합계에서 뺀 거래 포함" : "") + " · 조건 지우기",
                        systemImage: "xmark.circle")
                }
            }
            if let fact = selected ?? facts.first, let part = data.first(where: { $0.title == fact.category })
            {
                NavigationLink {
                    BreakdownView(part: part)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(fact.sentence, systemImage: selected == nil ? "bubble.left" : "sparkles")
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        if let change = state.book.costChanges(
                            fact.category, month: state.month, filter: filter,
                            now: state.clock
                        ).first(where: { ($0.amount > 0) == (fact.delta > 0) }) {
                            Text(change.explanation).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }.accessibilityHint("해당 분류 내역 보기")
                    .task(id: facts) {
                        highlight = nil
                        guard let choice = await DeviceAssistant.highlight(facts), !Task.isCancelled else {
                            return
                        }
                        highlight = choice
                    }
            }
            Section("어디에 얼마나 썼나요?") {
                if data.isEmpty { Text("이 기간에 지출이 없어요.").foregroundStyle(.secondary) }
                let maxValue = max(Int64(1), data.map { abs($0.totals.spend) }.max() ?? 1)
                ForEach(data) { part in
                    NavigationLink {
                        BreakdownView(part: part)
                    } label: {
                        HStack(spacing: 12) {
                            if !size.isAccessibilitySize { CategoryStamp(name: part.title) }
                            VStack(alignment: .leading, spacing: 7) {
                                amountLine(part)
                                ProgressView(value: Double(abs(part.totals.spend)), total: Double(maxValue))
                                    .tint(part.totals.spend < 0 ? .secondary : theme.ink)
                                    .animation(
                                        reduced ? nil : .smooth(duration: 0.28), value: part.totals.spend
                                    )
                                    .accessibilityHidden(true)
                            }
                        }.frame(minHeight: 46).padding(.vertical, 2)
                    }.accessibilityIdentifier("category-" + part.title)
                }
            }
            if let quiz = SpendingQuiz(
                state.book.list(state.month, filter, now: state.clock, analysis: true),
                includeExcluded: filter.includeExcluded)
            {
                Section("이달의 퀴즈 · 결제 횟수") { QuizView(quiz: quiz).id(state.key) }
            }
            Section("최근 6개월 동안 쓴 돈") { trend }
            if !shops.isEmpty {
                Section("많이 쓴 곳") {
                    ForEach(Array(shops.prefix(5))) { part in
                        NavigationLink {
                            BreakdownView(part: part)
                        } label: {
                            amountLine(part)
                        }
                    }
                }
            }
        }.listStyle(.plain).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $question, prompt: "식비가 왜 늘었지?")
            .toolbar {
                ToolbarItem(placement: .principal) { MonthControl() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("지출 종류", selection: $model.analysis.fixed) {
                            Text("전체").tag(Bool?.none)
                            Text("고정비").tag(Optional(true))
                            Text("변동비").tag(Optional(false))
                        }
                        Toggle("합계에서 뺀 거래도 보기", isOn: $model.analysis.includeExcluded)
                    } label: {
                        Image(
                            systemName: filter.active
                                ? "slider.horizontal.3.circle.fill" : "slider.horizontal.3")
                    }
                    .accessibilityLabel("분석 조건")
                }
            }.modifier(AddBar())
            .navigationDestination(
                isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } })
            ) {
                if let chosen { BreakdownView(part: chosen) }
            }
    }
    private func amountLine(_ part: Breakdown) -> some View {
        VStack(alignment: .leading) {
            let layout =
                size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text(part.title)
                if !size.isAccessibilitySize { Spacer() }
                Text(part.totals.spend.won).monospacedDigit().fontWeight(.medium)
            }
            if part.totals.refunds > 0 {
                Text("환불 " + part.totals.refunds.won).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func groups(_ base: Filter, byShop: Bool) -> [Breakdown] {
        var scope = base
        scope.spendingOnly = true
        let baseRows = state.book.list(state.month, scope, now: state.clock, analysis: true)
        let rows = byShop ? baseRows : state.book.byCategory(baseRows)
        let all = Dictionary(grouping: rows) { byShop ? $0.brand : $0.category }
        var result = [Breakdown]()
        for (title, group) in all where !title.isEmpty {
            var selected = scope
            if byShop { selected.brand = title } else { selected.category = title }
            result.append(
                Breakdown(
                    title: title, date: state.month, filter: selected, totals: Totals(group, include: true)))
        }
        return result.sorted {
            $0.totals.spend == $1.totals.spend ? $0.title < $1.title : $0.totals.spend > $1.totals.spend
        }
    }
    private var trend: some View {
        var scope = state.analysis
        scope.spendingOnly = true
        let points = (-5...0).map { offset -> Breakdown in
            let date = Seoul.offset(state.month, offset)
            let list = state.book.list(date, scope, now: state.clock, analysis: true)
            return Breakdown(
                title: Seoul.text(date, "M월"), date: date, filter: scope, totals: Totals(list, include: true))
        }
        return VStack {
            Chart(points) { item in
                BarMark(x: .value("월", item.title), y: .value("쓴 돈", item.totals.spend))
                    .foregroundStyle(theme.ink.opacity(item.date == state.month ? 1 : 0.4))
                    .cornerRadius(5)
            }
            .frame(height: 142)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let plot = proxy.plotFrame {
                        let frame = geo[plot]
                        Color.clear.contentShape(Rectangle()).onTapGesture { point in
                            if let title: String = proxy.value(atX: point.x - frame.minX),
                                let selected = points.first(where: { $0.title == title })
                            {
                                chosen = selected
                            }
                        }
                    }
                }
            }
            ForEach(Array(points.reversed())) { item in
                Button {
                    chosen = item
                } label: {
                    amountLine(item).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }
    @State private var chosen: Breakdown?
}
private struct BreakdownView: View {
    @Environment(Wallet.self) private var state
    let part: Breakdown
    var through: Int? = nil
    var body: some View {
        let rows = state.book.list(part.date, part.filter, now: state.clock, analysis: true).filter {
            Seoul.calendar.component(.day, from: $0.date) <= (through ?? 31)
        }
        List {
            VStack(alignment: .leading, spacing: 5) {
                Text(
                    Seoul.text(part.date, "yyyy년 M월")
                        + (through.map {
                            " · "
                                + String(
                                    min(
                                        $0,
                                        Seoul.calendar.range(of: .day, in: .month, for: part.date)?.count
                                            ?? 31)) + "일까지"
                        } ?? "")
                        + (part.filter.fixed.map { $0 ? " · 고정비" : " · 변동비" } ?? "")
                        + (part.filter.includeExcluded ? " · 합계에서 뺀 거래 포함" : "")
                )
                .font(.subheadline).foregroundStyle(.secondary)
                Text(Totals(rows, include: true).spend.won).monospacedDigit().font(.title.bold())
            }
            DayGroups(rows: rows, include: true)
        }.listStyle(.plain).navigationTitle(part.title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct CategoryAnswerView: View {
    @Environment(Wallet.self) private var state
    let question: String
    @State private var choice: String?
    @State private var interpreting = false
    var body: some View {
        let category = CategoryChange.category(for: question) ?? choice
        Section("어디에 더 쓰고 덜 썼나요?") {
            if let category {
                let report = CategoryChange(
                    book: state.book, month: state.month, now: state.clock,
                    base: state.analysis, category: category)
                if let delta = report.delta {
                    let direction = delta == 0 ? "같아요" : abs(delta).won + (delta > 0 ? " 증가" : " 감소")
                    Text(category + " · " + direction).font(.headline).monospacedDigit()
                    if let split = report.breakdown { Text(split).font(.subheadline) }
                    if let cause = state.book.costChanges(
                        category, month: state.month, filter: state.analysis,
                        now: state.clock
                    ).first {
                        Text(cause.explanation).font(.footnote)
                    }
                } else {
                    Text(category + " · 비교할 기록이 부족해요")
                }
                period(report.current, report: report)
                period(report.previous, report: report)
            } else {
                Text(interpreting ? "어디에 쓴 돈인지 찾고 있어요…" : "궁금한 분류를 입력해 주세요. 예를 들어 ‘식비가 왜 늘었지?’")
            }
        }
        .task(id: question) {
            choice = nil
            interpreting = false
            guard CategoryChange.category(for: question) == nil, DeviceAssistant.available else { return }
            interpreting = true
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            let result = await DeviceAssistant.interpret(question)
            guard !Task.isCancelled else { return }
            interpreting = false
            if let result, result.category != "미분류" { choice = result.category }
        }
    }
    private func period(_ value: CategoryChange.Period, report: CategoryChange) -> some View {
        let totals = Totals(value.rows, include: true)
        let part = Breakdown(
            title: report.filter.category ?? "지출", date: value.month,
            filter: report.filter, totals: totals)
        return NavigationLink {
            BreakdownView(part: part, through: report.through)
        } label: {
            VStack(alignment: .leading) {
                let end = min(
                    report.through ?? 31,
                    Seoul.calendar.range(of: .day, in: .month, for: value.month)?.count ?? 31)
                Text(Seoul.text(value.month, "M월") + " 1~\(end)일 · " + totals.spend.won).monospacedDigit()
                Text("기록한 날 \(value.days)일 · 확정 \(value.rows.count)건").font(.caption)
            }
        }
    }
}
