import SwiftUI

struct BundleChoice: View {
    let bundle: NoticeBundle
    let separate: () -> Void
    @Environment(Wallet.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var drag: CGFloat = 0
    @State private var suggested = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("같은 결제인가요?").font(.title3.bold())
            if abs(drag) > 35 {
                Label(
                    drag < 0 ? "따로 확인" : (bundle.namesMatch || suggested ? "한 건만 확정" : "사용처 확인"),
                    systemImage: drag < 0 ? "arrow.left" : "arrow.right"
                ).font(.headline)
            } else {
                Text(bundle.namesMatch || suggested ? "한 건으로 확정하면 첫 번째 내역만 남아요." : "사용처가 달라요. 따로 확인해 주세요.")
                    .font(
                        .footnote)
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(bundle.all) { row in
                    Text(row.display + " · " + row.category + " · " + row.value.won).bold().monospacedDigit()
                    if !row.method.isEmpty { Text(row.method).font(.caption) }
                    NoticeComparison(row: row)
                    Divider()
                }
            }
            .contentShape(Rectangle())
            .offset(x: reduced ? 0 : min(65, max(-65, drag)))
            .simultaneousGesture(
                DragGesture(minimumDistance: 24).updating($drag) { value, offset, _ in
                    if abs(value.translation.width) > abs(value.translation.height) * 1.5 {
                        offset = value.translation.width
                    }
                }.onEnded { value in
                    let x = value.translation.width
                    guard abs(x) > max(90, abs(value.translation.height) * 1.5), !busy else { return }
                    if x > 0 { confirm() } else { separate() }
                })
            if let error { Text(error).font(.footnote) }
            if suggested { Label("AI가 같은 곳으로 판단했어요. 이름을 확인해 주세요.", systemImage: "sparkles").font(.footnote) }
            ViewThatFits(in: .horizontal) {
                HStack { actions }.fixedSize(horizontal: true, vertical: false)
                VStack { actions }
            }.controlSize(.large)
        }
        .disabled(busy)
        .task(id: bundle) {
            suggested = false
            guard !bundle.namesMatch else { return }
            for other in bundle.others {
                guard
                    await DeviceAssistant.similarName(other.merchant, among: [bundle.primary.merchant]) != nil
                else { return }
            }
            if !Task.isCancelled { suggested = true }
        }
    }
    @ViewBuilder private var actions: some View {
        Button("← 따로 확인", action: separate).buttonStyle(.bordered).opacity(drag > 40 ? 0.5 : 1)
        Button("한 건만 확정 →", action: confirm).disabled(!bundle.namesMatch && !suggested).buttonStyle(
            .borderedProminent
        ).opacity(drag < -40 ? 0.5 : 1)
            .accessibilityIdentifier("confirmBundle")
    }
    private func confirm() {
        guard !busy, bundle.namesMatch || suggested else { return }
        busy = true
        let group = bundle
        Task {
            defer { busy = false }
            do {
                let undo = try await Store.shared.update { try $0.confirmBundle(group) }
                await state.refresh()
                state.toast = Feedback(message: "한 건으로 기록했어요", undo: undo)
            } catch {
                self.error = error.localizedDescription
                await state.refresh()
            }
        }
    }
}

struct ChangePreview: View {
    let request: EditRequest
    let applied: () -> Void
    @Environment(Wallet.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                Section("바뀌는 거래의 합계") {
                    Text(request.labels.joined(separator: " · "))
                    Text(request.action.label).font(.headline)
                    LabeledContent("쓴 돈", value: request.before.spend.won + " → " + request.after.spend.won)
                    LabeledContent("들어온 돈", value: request.before.income.won + " → " + request.after.income.won)
                    if request.skipped > 0 { Text("시각이 없거나 품목을 나눈 \(request.skipped)건은 건너뛰었어요.") }
                    if let error { Text(error) }
                }
                Section(
                    "대상 \(request.targets.count)건 · 연결된 환불 \(request.affected.count-request.targets.count)건"
                ) {
                    ForEach(request.affected) { row in
                        VStack(alignment: .leading) {
                            LabeledContent(row.display, value: row.value.won)
                            Text(
                                [
                                    Seoul.text(row.date, row.estimated ? "yy.M.d" : "yy.M.d HH:mm"),
                                    row.kind.rawValue, row.displayCategory, row.fixed ? "고정비" : "변동비",
                                    row.excluded ? "합계에서 뺌" : "합계에 들어간 거래",
                                ].joined(separator: " · ")
                            ).font(.caption)
                        }
                    }
                }
            }.monospacedDigit().navigationTitle("바뀔 내용 확인").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    Button("\(request.targets.count)건 변경하기") {
                        guard !busy else { return }
                        busy = true
                        let plan = request
                        Task {
                            defer { busy = false }
                            do {
                                let undo = try await Store.shared.update { try $0.performEdit(plan) }
                                await state.refresh()
                                applied()
                                dismiss()
                                state.toast = Feedback(message: "\(plan.targets.count)건을 변경했어요", undo: undo)
                            } catch { self.error = error.localizedDescription }
                        }
                    }.buttonStyle(.borderedProminent).controlSize(.large).padding(8).accessibilityIdentifier(
                        "applyEdit")
                }.disabled(busy).interactiveDismissDisabled(busy)
        }
    }
}
