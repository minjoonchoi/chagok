import SwiftUI

struct QuizView: View {
    let quiz: SpendingQuiz
    @State private var answer: String?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("어느 쪽에 더 자주 썼을까요?", systemImage: "sparkles").font(.headline)
            if let answer {
                HStack {
                    if quiz.correct(answer) {
                        SceneFriend(scene: .complete).frame(width: 52, height: 48)
                    }
                    Text(quiz.correct(answer) ? "정답이에요!" : "함께 확인해 봐요").font(.subheadline.bold())
                }
                ForEach(quiz.options, id: \.self) { name in
                    LabeledContent(name, value: "\(quiz.counts[name,default:0])회")
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { options }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) { options }
                }
            }
        }.onChange(of: quiz) { answer = nil }
    }
    @ViewBuilder var options: some View {
        ForEach(quiz.options, id: \.self) { name in
            Button(name) { withAnimation(reduced ? nil : .smooth(duration: 0.2)) { answer = name } }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                .accessibilityIdentifier("guess-" + name)
        }
    }
}

struct PulseView: View {
    let pulse: SpendingPulse
    let previous: Int64?
    @Environment(Wallet.self) private var state
    @State private var headline: String?
    @Environment(\.chagokTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded = false
    var body: some View {
        let report = MonthlyReview(state.book, month: state.month, filter: state.analysis, now: state.clock)
        VStack(alignment: .leading, spacing: 12) {
            let layout =
                typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    Text(pulse.delta == nil ? "지출 분석" : pulse.basis)
                        .font(.caption.weight(.semibold)).foregroundStyle(theme.ink)
                    Text(pulse.comparison).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                    if pulse.delta == nil {
                        Text(pulse.basis).font(.subheadline)
                    } else if let percent = pulse.percent {
                        Text("평균보다 \(abs(percent))% " + (percent > 0 ? "더 썼어요" : "덜 썼어요")).font(
                            .subheadline.weight(.medium))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                FriendButton { PocketFriend(trigger: pulse.totals.spend, mood: pulse.mood) }.frame(
                    width: 102, height: 98)
            }
            if let average = pulse.average, pulse.delta != nil {
                let high = max(average, pulse.totals.spend)
                meter(pulse.untilDay == nil ? "선택한 달" : "이번 달", pulse.totals.spend, high, theme.ink)
                meter("평균", average, high, Color.secondary)
            } else {
                Text("기록한 거래 \(pulse.count)건 · 쓴 돈 \(pulse.totals.spend.won)").font(.subheadline)
            }
            if report.lines.count > 1 {
                Text(headline ?? report.lines[1]).font(.subheadline).fixedSize(
                    horizontal: false, vertical: true
                )
                .task(id: report) {
                    headline = nil
                    let choice = await DeviceAssistant.highlight(report)
                    if !Task.isCancelled { headline = choice }
                }
            }
            if !pulse.filtered {
                Divider()
                Label(pulse.balance, systemImage: "wallet.pass").font(.subheadline.weight(.medium))
            }
        }.monospacedDigit().padding(16).background(theme.wash, in: RoundedRectangle(cornerRadius: 24))
            .listRowSeparator(.hidden)
        DisclosureGroup("한 달 돌아보기", isExpanded: $expanded) {
            if expanded {
                MonthlyDetails(report: report)
            }
            if let previous, report.lines.count == 1 && report.mean == nil {
                Text(
                    previous == 0
                        ? "지난달과 같아요" : "지난달보다 \(abs(previous).won) " + (previous > 0 ? "더 썼어요" : "덜 썼어요"))
            }
            ForEach(pulse.samples, id: \.month) { sample in
                LabeledContent(Seoul.text(sample.month, "yyyy년 M월"), value: sample.spend.won)
            }
            Text(pulse.explanation).font(.footnote).foregroundStyle(.secondary)
        }.font(.subheadline).accessibilityIdentifier("pulseDetails")
    }
    private func meter(_ label: String, _ value: Int64, _ high: Int64, _ color: Color) -> some View {
        VStack(spacing: 5) {
            LabeledContent(label, value: value.won).font(.subheadline)
            if value >= 0 {
                ProgressView(value: Double(value), total: Double(high)).tint(color)
                    .animation(reduced ? nil : .smooth(duration: 0.28), value: value).accessibilityHidden(
                        true)
            }
        }
    }
}

private struct MonthlyDetails: View {
    let report: MonthlyReview
    @Environment(Wallet.self) private var state
    @State private var factor = 100
    var body: some View {
        ForEach(report.lines, id: \.self) { line in Text(line) }
        if let average = report.mean {
            LabeledContent("한 번에 쓴 돈 · 환불 전 평균", value: average.won)
            LabeledContent("주말에 쓴 돈", value: report.weekend.won)
        }
        if let change = report.change { LabeledContent("결제 금액이 얼마나 달라졌나요?", value: change) }
        if let pace = report.pace, report.remainingDays > 0 {
            let daily = pace * Int64(factor) / 100
            if let total = report.project(daily: daily) {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("이번 달 말까지 쓸 돈", value: total.won).bold()
                    Picker("하루에 쓸 돈 · 고정비 제외", selection: $factor) {
                        Text("20% 덜 쓰기").tag(80)
                        Text("지금처럼").tag(100)
                        Text("20% 더 쓰기").tag(120)
                    }.pickerStyle(.segmented)
                    Text(
                        "오늘까지 \(report.spend.won) + 앞으로 낼 고정비 \(report.pending.won) + 내일부터 \(report.remainingDays)일간 하루 \(daily.won)"
                    ).font(.caption)
                    if let limit = state.book.prefs.budgets[state.key] {
                        Text("예산보다 " + abs(limit - total).won + (limit >= total ? " 남을 수 있어요" : " 초과할 수 있어요"))
                    }
                }.monospacedDigit()
            }
        }
        if let amount = report.typical, state.book.prefs.budgets[state.key] == nil {
            VStack(alignment: .leading) {
                Text("최근 3개월 중 결제 기록이 있는 달만 골라 월평균을 냈어요.").font(.caption)
                Button("이번 달 예산을 \(amount.won)으로 설정") {
                    let key = state.key
                    Task {
                        do {
                            try await state.configure {
                                if $0.budgets[key] == nil { $0.budgets[key] = amount }
                            }
                        } catch { state.problem = error.localizedDescription }
                    }
                }.frame(minHeight: 44).buttonStyle(.borderless)
            }
        }
    }
}
