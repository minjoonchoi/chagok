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
                        SceneRabbit(scene: .complete).frame(width: 52, height: 48)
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
    @Environment(\.chagokTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded = false
    var body: some View {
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
                        Text("평균 대비 \(abs(percent))% " + (percent > 0 ? "증가" : "감소")).font(
                            .subheadline.weight(.medium))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                PocketRabbit(trigger: pulse.totals.spend, mood: pulse.mood).frame(width: 102, height: 98)
            }
            if let average = pulse.average, pulse.delta != nil {
                let high = max(average, pulse.totals.spend)
                meter(pulse.untilDay == nil ? "선택한 달" : "이번 달", pulse.totals.spend, high, theme.ink)
                meter("평균", average, high, Color.secondary)
            } else {
                Text("확정 기록 \(pulse.count)건 · 순지출 \(pulse.totals.spend.won)").font(.subheadline)
            }
            if !pulse.filtered {
                Divider()
                Label(pulse.balance, systemImage: "wallet.pass").font(.subheadline.weight(.medium))
            }
        }.monospacedDigit().padding(16).background(theme.wash, in: RoundedRectangle(cornerRadius: 24))
            .listRowSeparator(.hidden)
        DisclosureGroup("비교 기준과 지난달 지출", isExpanded: $expanded) {
            if let previous {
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
