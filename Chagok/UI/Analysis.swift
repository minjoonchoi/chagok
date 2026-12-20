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
    @State private var highlight: SpendingHighlight?
    var body: some View {
        @Bindable var model = state
        let filter = state.analysis
        let insight = state.book.pulse(state.month, filter, now: state.clock)
        let comparison = state.book.comparison(state.month, filter, now: state.clock)
        let data = groups(filter, byShop: false)
        let shops = groups(filter, byShop: true)
        let facts = SpendingHighlight.candidates(state.book, month: state.month, filter: filter, now: state.clock)
        let selected = highlight.flatMap { facts.contains($0) ? $0 : nil }
        List {
            PulseView(pulse: insight, previous: comparison)
            if filter.active {
                Button {
                    state.analysis = Filter()
                } label: {
                    let kind = filter.fixed.map { $0 ? "고정비" : "변동비" } ?? "전체"
                    Label(
                        kind + (filter.includeExcluded ? " · 제외 거래 포함" : "") + " · 초기화",
                        systemImage: "xmark.circle")
                }
            }
            if let fact = selected ?? facts.first, let part = data.first(where: { $0.title == fact.category }) {
                NavigationLink {
                    BreakdownView(part: part)
                } label: {
                    Label(fact.sentence, systemImage: selected == nil ? "bubble.left" : "sparkles")
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }.accessibilityHint("해당 분류 내역 보기")
                .task(id: facts) {
                    highlight = nil
                    guard let choice = await DeviceAssistant.highlight(facts), !Task.isCancelled else { return }
                    highlight = choice
                }
            }
            Section("분류별 순지출") {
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
                Section("이달의 퀴즈 · 지출 횟수") { QuizView(quiz: quiz).id(state.key) }
            }
            Section("최근 6개월 순지출") { trend }
            if !shops.isEmpty {
                Section("상위 사용처") {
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
            .toolbar {
                ToolbarItem(placement: .principal) { MonthControl() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("비용", selection: $model.analysis.fixed) {
                            Text("전체").tag(Bool?.none)
                            Text("고정비").tag(Optional(true))
                            Text("변동비").tag(Optional(false))
                        }
                        Toggle("통계에서 제외한 거래 포함", isOn: $model.analysis.includeExcluded)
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
        let rows = state.book.list(state.month, scope, now: state.clock, analysis: true)
        let all = Dictionary(grouping: rows) { byShop ? $0.merchant : $0.category }
        var result = [Breakdown]()
        for (title, group) in all where !title.isEmpty {
            var selected = scope
            if byShop { selected.merchant = title } else { selected.category = title }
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
                BarMark(x: .value("월", item.title), y: .value("순지출", item.totals.spend))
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
    var body: some View {
        let rows = state.book.list(part.date, part.filter, now: state.clock, analysis: true)
        List {
            VStack(alignment: .leading, spacing: 5) {
                Text(
                    Seoul.text(part.date, "yyyy년 M월")
                        + (part.filter.fixed.map { $0 ? " · 고정비" : " · 변동비" } ?? "")
                        + (part.filter.includeExcluded ? " · 제외 거래 포함" : "")
                )
                .font(.subheadline).foregroundStyle(.secondary)
                Text(Totals(rows, include: true).spend.won).monospacedDigit().font(.title.bold())
            }
            DayGroups(rows: rows, include: true)
        }.listStyle(.plain).navigationTitle(part.title).navigationBarTitleDisplayMode(.inline)
    }
}
