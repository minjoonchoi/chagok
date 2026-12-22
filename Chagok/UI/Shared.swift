import SwiftUI

struct MonthControl: View {
    @Environment(Wallet.self) private var state
    @State private var picking = false
    @State private var draft = Date()
    var body: some View {
        HStack(spacing: 0) {
            Button {
                state.month = Seoul.offset(state.month, -1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("이전 달")
            Button {
                draft = state.month
                picking = true
            } label: {
                HStack(spacing: 4) {
                    Text(Seoul.text(state.month, "yyyy년 M월")).font(.headline)
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }.frame(minHeight: 44)
            }.foregroundStyle(.primary)
            Button {
                state.month = Seoul.offset(state.month, 1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.accessibilityLabel("다음 달").disabled(state.month >= Seoul.month(Date()))
        }
        .sheet(isPresented: $picking) {
            NavigationStack {
                VStack {
                    HStack {
                        Picker(
                            "연도",
                            selection: Binding(
                                get: { Seoul.calendar.component(.year, from: draft) },
                                set: { year in
                                    let amount = year - Seoul.calendar.component(.year, from: draft)
                                    draft = min(Seoul.offset(draft, 12 * amount), Seoul.month(Date()))
                                })
                        ) {
                            ForEach(1900...Seoul.calendar.component(.year, from: Date()), id: \.self) {
                                year in
                                Text(String(year) + "년").tag(year)
                            }
                        }
                        Picker(
                            "월",
                            selection: Binding(
                                get: { Seoul.calendar.component(.month, from: draft) },
                                set: { month in
                                    draft = Seoul.offset(
                                        draft, month - Seoul.calendar.component(.month, from: draft))
                                })
                        ) {
                            let last =
                                Seoul.calendar.isDate(draft, equalTo: Date(), toGranularity: .year)
                                ? Seoul.calendar.component(.month, from: Date()) : 12
                            ForEach(1...last, id: \.self) { month in Text("\(month)월").tag(month) }
                        }
                    }.pickerStyle(.wheel)
                    Button("이번 달") {
                        state.month = Seoul.month(Date())
                        picking = false
                    }
                }
                .navigationTitle("월 선택").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("취소") { picking = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("적용") {
                            state.month = Seoul.month(draft)
                            picking = false
                        }
                    }
                }
            }.presentationDetents([.medium, .large])
        }
    }
}

struct AddBar: ViewModifier {
    @Environment(Wallet.self) private var state
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                NavigationLink {
                    CaptureView()
                } label: {
                    Label("가져오기", systemImage: "photo.on.rectangle").font(.subheadline.weight(.medium)).frame(
                        minHeight: 44)
                }.accessibilityIdentifier("captureImport").accessibilityLabel("사진이나 명세서에서 가져오기")
                    .buttonStyle(.borderless).disabled(!state.loaded)
                Spacer()
                Button {
                    state.editor = Entry(author: state.book.prefs.author, date: Date())
                } label: {
                    Label("거래 추가", systemImage: "plus").padding(.horizontal, 8).frame(minHeight: 24)
                }
                .accessibilityIdentifier("add")
                .font(.headline).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .controlSize(.large).disabled(!state.loaded)
            }.padding(.horizontal).padding(.vertical, 5)
                .background(.thinMaterial)
        }
    }
}

struct EntryLine: View {
    @Environment(Wallet.self) private var state
    @Environment(\.dynamicTypeSize) private var size
    let row: Entry
    var info: String {
        [
            row.kind.rawValue, row.displayCategory, row.method, row.excluded ? "합계에서 뺌" : "",
            row.fixed ? "고정비" : "",
            Seoul.text(row.date, "HH:mm") + (row.estimated ? "경" : ""),
        ]
        .filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var body: some View {
        if let other = state.book.partner(row) {
            NavigationLink {
                List {
                    if let current = state.book.item(row.id), let partner = state.book.partner(current) {
                        TransferComparison(first: current, second: partner)
                    } else {
                        Text("이체 연결이 해제됐어요.")
                    }
                }.navigationTitle("내 계좌 이체")
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.accountLabel(row) + " → " + state.accountLabel(other)).font(.headline)
                    Text("내 계좌 이체 · " + row.value.won).monospacedDigit()
                    Text(Seoul.text(row.date, "HH:mm") + " · 합계에서 뺌").font(.caption).foregroundStyle(
                        .secondary)
                }.frame(minHeight: 44)
            }
        } else {
            HStack {
                Button {
                    state.editor = state.book.item(row.id) ?? row
                } label: {
                    let layout =
                        size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        if !size.isAccessibilitySize {
                            CategoryStamp(name: row.kind == .expense ? row.category : row.kind.rawValue)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.display).font(.body.weight(.medium))
                            Text(info).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(row.kind.sign + row.value.won).font(.body.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(
                                row.kind == .income || row.kind == .refund ? ChagokTheme.mint.ink : .primary
                            )
                            .minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(
                                1)
                    }.frame(minHeight: 50).contentShape(Rectangle())
                }
                .accessibilityLabel(
                    Seoul.stamp(row.date) + ", " + row.display + ", " + info + ", " + row.value.won
                )
                .buttonStyle(.plain)
                if row.category == "미분류" && row.kind != .refund && state.book.item(row.id)?.parts == nil {
                    Menu {
                        ForEach(categories, id: \.self) { category in
                            Button(category) {
                                var changed = row
                                changed.category = category
                                state.quick(changed, "분류했어요")
                            }
                        }
                    } label: {
                        Image(systemName: "tag").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("바로 분류").buttonStyle(.borderless)
                }
            }
            .swipeActions(allowsFullSwipe: false) {
                Button("삭제", role: .destructive) {
                    var copy = state.book.item(row.id) ?? row
                    copy.deleted = true
                    state.quick(copy, "삭제했어요")
                }
            }
        }
    }
}
struct DayGroups: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let rows: [Entry]
    let include: Bool
    var body: some View {
        let sections = Dictionary(grouping: rows) { Seoul.calendar.startOfDay(for: $0.date) }
        ForEach(sections.keys.sorted(by: >), id: \.self) { date in
            let day = sections[date] ?? []
            Section {
                ForEach(day) { entry in EntryLine(row: entry) }
            } header: {
                let layout =
                    typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Text(Seoul.text(date, "M월 d일 EEEE"))
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Text("쓴 돈 " + Totals(day, include: include).spend.won).monospacedDigit()
                }.font(.caption.weight(.medium))
            }
        }
    }
}

struct LedgerSummary: View {
    @Environment(Wallet.self) private var state
    let pulse: SpendingPulse
    private var totals: Totals { pulse.totals }
    @Environment(\.chagokTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var help = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: 4) {
                        headline.fixedSize(horizontal: true, vertical: true)
                        Spacer(minLength: 0)
                        FriendButton {
                            if state.book.rows.isEmpty {
                                SceneFriend(scene: .welcome)
                            } else {
                                PocketFriend(trigger: totals.spend, mood: pulse.mood)
                            }
                        }.frame(width: 92, height: 82)
                    }
                }
                headline.fixedSize(horizontal: false, vertical: true)
            }
            Text(pulse.comparison).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                .monospacedDigit()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { figures }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading) { figures }
            }.font(.subheadline).monospacedDigit().foregroundStyle(.primary.opacity(0.8))
            if let limit = state.book.prefs.budgets[state.key] {
                let delta = limit - totals.spend
                Text(delta >= 0 ? "예산 " + delta.won + " 남음" : "예산 " + (-delta).won + " 초과")
                    .font(.subheadline.bold()).foregroundStyle(theme.ink)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(
                LinearGradient(
                    colors: [theme.wash, theme.wash.opacity(0.56)], startPoint: .topLeading,
                    endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .alert("쓴 돈은 어떻게 계산하나요?", isPresented: $help) {
                Button("닫기", role: .cancel) {}
            } message: {
                Text(
                    Seoul.text(state.month, "yyyy년 M월")
                        + "에 쓴 돈에서 그달에 환불받은 돈을 뺐어요. 내 계좌 이체, 정산, 아직 확정하지 않은 거래와 합계에서 뺀 거래는 세지 않아요. " + pulse.explanation)
            }
    }
    private var headline: some View {
        Button {
            help = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(
                        (state.month == Seoul.month(Date()) ? "이번 달" : Seoul.text(state.month, "M월")) + " 쓴 돈"
                    )
                    Image(systemName: "info.circle").accessibilityHidden(true)
                }.font(.subheadline.weight(.medium)).foregroundStyle(theme.ink)
                Text(totals.spend.won).font(.largeTitle.bold()).monospacedDigit()
                    .contentTransition(reduced ? .identity : .numericText(value: Double(totals.spend)))
                    .animation(reduced ? nil : .smooth(duration: 0.28), value: totals.spend)
                    .accessibilityIdentifier("total")
            }
        }.buttonStyle(.plain).accessibilityHint("쓴 돈 계산 방법 보기")
    }
    @ViewBuilder var figures: some View {
        if totals.income > 0 {
            Text("들어온 돈 " + totals.income.won)
            if totals.net < 0 {
                Text("더 쓴 돈 " + (-totals.net).won)
                    .accessibilityLabel("들어온 돈보다 " + (-totals.net).won + " 더 썼어요")
            } else {
                Text("쓰고 남은 돈 " + totals.net.won)
            }
        } else {
            Text("아직 들어온 돈을 기록하지 않았어요")
        }
    }
}
