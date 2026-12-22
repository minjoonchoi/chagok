import SwiftUI

// Keep the choice outside the swipe gesture. It updates only this draft.
struct RecurringChoice: View {
    @Environment(Wallet.self) private var state
    @Environment(\.chagokTheme) private var theme
    let row: Entry
    @Binding var busy: Bool

    var body: some View {
        let months = state.book.recurringMonths(for: row, index: state.recurring, now: state.clock)
        if months != nil || (row.kind == .expense && row.selectable && row.fixed) {
            Button {
                guard !busy else { return }
                busy = true
                let snapshot = row
                Task {
                    defer { busy = false }
                    do {
                        let undo = try await Store.shared.update { try $0.toggleRecurringDraft(snapshot) }
                        await state.refresh()
                        state.toast = Feedback(
                            message: snapshot.fixed ? "고정비를 해제했어요" : "이 제안을 고정비 지출로 선택했어요", undo: undo)
                    } catch {
                        await state.refresh()
                        state.problem = error.localizedDescription
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: row.fixed ? "checkmark.circle.fill" : "repeat")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            row.fixed
                                ? "고정비로 선택됨" : (row.review == .transfer ? "정기결제를 고정비로 표시" : "매달 내는 돈이면 고정비로 표시")
                        ).font(.subheadline.bold())
                        if let months {
                            Text("\(months)개월 연속 같은 금액").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.borderless).foregroundStyle(theme.ink)
                .accessibilityAddTraits(row.fixed ? .isSelected : [])
                .accessibilityHint("이 제안만 수정해요. 장부에는 거래 확정 후 반영돼요.")
                .accessibilityIdentifier("recurringChoice")
        }
    }
}

struct RecurringView: View {
    @Environment(Wallet.self) private var state
    @Environment(\.chagokTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var saving = false
    var body: some View {
        List {
            ForEach(state.variableBills) { bill in
                Section("매달 금액이 달라 고정비로 표시하지 않았어요") {
                    DisclosureGroup(bill.rows[0].display + " · " + String(bill.rows.count) + "개월 연속") {
                        ForEach(bill.rows) { row in
                            Button {
                                state.editor = row
                            } label: {
                                LabeledContent(Seoul.text(row.date, "M월 d일"), value: row.value.won)
                            }
                        }
                        Text("항목을 누르면 고정비로 표시하거나 해제할 수 있어요. 앞으로 낼 고정비에는 포함하지 않아요.").font(.footnote)
                    }
                    Button("이 제안 닫기") {
                        state.transferAction("제안을 닫았어요") { try $0.dismissBill(bill) }
                    }.buttonStyle(.borderless)
                }
            }
            if state.recurring.suggestions.isEmpty && state.variableBills.isEmpty {
                ContentUnavailableView("정기결제 제안을 모두 확인했어요", systemImage: "checkmark.circle")
                    .accessibilityIdentifier("recurringDone")
            } else if !state.recurring.suggestions.isEmpty {
                Text("같은 곳에 같은 금액을 두 달 이상 연속으로 냈어요. 자동이체나 매달 내는 돈이면 고정비로 표시 분류해 보세요.")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(state.recurring.suggestions) { series in
                    Section {
                        let latest = series.payments[0]
                        VStack(alignment: .leading, spacing: 6) {
                            Label(latest.display, systemImage: "repeat").font(.headline)
                            Text("회당 " + latest.value.won).font(.title3.bold()).monospacedDigit()
                            Text("\(series.months)개월 연속 · \(series.payments.count)건").font(.subheadline)
                                .foregroundStyle(theme.ink)
                        }
                        Text(series.pattern).font(.footnote)
                        DisclosureGroup("결제 내역 확인") {
                            ForEach(series.payments) { row in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(Seoul.text(row.date, "yyyy년 M월 d일"))
                                    Text(
                                        [row.display, row.category, row.fixed ? "이미 고정비" : "바꿀 거래"]
                                            .joined(separator: " · ")
                                    ).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        let layout =
                            typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                        layout {
                            Button("아니에요") { decide(series, accept: false) }
                                .buttonStyle(.borderless).frame(minHeight: 44)
                                .accessibilityLabel(latest.display + " 정기결제 제안 닫기")
                                .accessibilityIdentifier("declineRecurring")
                            if !typeSize.isAccessibilitySize { Spacer() }
                            Button("\(series.targets.count)건 고정비로") { decide(series, accept: true) }
                                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                                .controlSize(.large).accessibilityIdentifier("acceptRecurring")
                        }
                    } footer: {
                        Text("기존 내역에 고정비 표시만 더해요. 실제로 결제되거나 자동이체가 신청되지 않아요.")
                    }
                }
            }
        }.navigationTitle("정기결제 제안").navigationBarTitleDisplayMode(.inline)
            .disabled(saving)
    }

    private func decide(_ series: RecurringSeries, accept: Bool) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let undo = try await Store.shared.update { try $0.decideRecurring(series, accept: accept) }
                await state.refresh()
                state.toast = Feedback(
                    message: accept ? "\(series.targets.count)건을 고정비로 분류했어요" : "정기결제 제안을 닫았어요",
                    undo: undo)
            } catch {
                await state.refresh()
                state.problem = error.localizedDescription
            }
        }
    }
}
