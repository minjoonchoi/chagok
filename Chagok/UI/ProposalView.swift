import PhotosUI
import SwiftUI

struct NoticeComparison: View {
    let row: Entry
    @Environment(\.scenePhase) private var phase

    @ViewBuilder var body: some View {
        if let notice = row.proposal?.notice, !notice.text.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                let title = row.source == "거래 문자" ? "받은 문자" : "받은 알림"
                Label(
                    title + " · " + row.source + " · " + Seoul.stamp(row.received),
                    systemImage: row.source == "거래 문자" ? "message" : "bell"
                )
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if phase == .active {
                    if !notice.title.isEmpty { Text(verbatim: notice.title).fontWeight(.semibold) }
                    if !notice.subtitle.isEmpty { Text(verbatim: notice.subtitle) }
                    if !notice.body.isEmpty { Text(verbatim: notice.body) }
                } else {
                    Text("알림 내용을 가렸어요")
                }
            }
            .font(.subheadline).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .privacySensitive().accessibilityElement(children: .combine)
            .accessibilityIdentifier("noticePreview")
        }
    }
}

struct InboxView: View {
    @Environment(Wallet.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Environment(\.chagokTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scope: Set<UUID>?
    @State private var skipped = Set<UUID>()
    @State private var listMode = false
    @State private var separated = Set<UUID>()
    @State private var postponed = Set<UUID>()
    @State private var busy = false
    @State private var original = false
    @State private var message: String?
    var initialIDs: Set<UUID>? = nil
    var photos: [PhotosPickerItem] = []
    var failures: [String] = []

    var body: some View {
        let ids = scope ?? state.book.reviewScope(initialIDs)
        let items = state.book.reviewItems(ids)
        let ready = items.filter(\.selectable)
        let check = items.filter { !$0.selectable }
        let chosen = ready.filter { !skipped.contains($0.id) }
        let expenses = chosen.filter { $0.kind == .expense && $0.parts == nil }
        let newcomers = initialIDs == nil && state.book.inbox.contains(where: { !ids.contains($0.id) })
        Group {
            if listMode {
                List {
                    if initialIDs == nil && state.book.inbox.contains(where: { !ids.contains($0.id) }) {
                        Button("새로 온 제안도 보기") { scope = state.book.reviewScope(nil) }
                    }
                    if items.isEmpty {
                        VStack(spacing: 10) {
                            SceneFriend(scene: .complete).frame(width: 96, height: 90)
                            Text("차곡이와 함께 정리 끝!").font(.headline)
                            Button("돌아가기") { dismiss() }.buttonStyle(.bordered)
                        }.frame(maxWidth: .infinity).padding(.vertical)
                    } else {
                        Section {
                            HStack(spacing: 12) {
                                PocketFriend(
                                    trigger: Int64(ready.count), mood: check.isEmpty ? .steady : .learning
                                )
                                .frame(width: 68, height: 64)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(check.isEmpty ? "모두 준비됐어요" : "\(check.count)건만 살펴봐 주세요").font(
                                        .headline)
                                    Text("전체 \(items.count)건 · 확정 가능 \(ready.count)건").font(.subheadline)
                                    ProgressView(value: Double(ready.count), total: Double(items.count))
                                        .animation(
                                            reduced ? nil : .smooth(duration: 0.25), value: ready.count)
                                }
                            }.padding(.vertical, 6).listRowBackground(theme.wash)
                            if !photos.isEmpty {
                                Button("사진과 비교하기", systemImage: "photo.on.rectangle") { original = true }
                            }
                            ForEach(failures, id: \.self) { Text($0).font(.footnote) }
                        } footer: {
                            Text("확정한 거래만 내역에 저장해요. 나머지는 거래 제안에 남아요.")
                        }
                        if !check.isEmpty {
                            Section("확인이 필요한 거래") {
                                ForEach(check) { row in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(row.proposalContext).font(.caption).foregroundStyle(.secondary)
                                        if let other = state.book.uniquePartner(row) {
                                            TransferComparison(first: row, second: other).id(other.id)
                                        } else {
                                            if row.waiting && !state.book.matches(row).isEmpty {
                                                DisclosureGroup("내 계좌 사이에 오간 돈인지 확인") {
                                                    ForEach(state.book.matches(row)) { other in
                                                        TransferComparison(first: row, second: other)
                                                    }
                                                }
                                            }
                                            NoticeComparison(row: row)
                                            if let prior = state.book.item(row.duplicateOf) {
                                                NoticeComparison(row: prior)
                                            }
                                            ReviewLine(row: row)
                                            RecurringChoice(row: row, busy: $busy)
                                        }
                                    }.padding(.vertical, 3)
                                }
                            }
                        }
                        if !ready.isEmpty {
                            Section {
                                ForEach(ready) { row in
                                    ProposalLine(row: row, selected: !skipped.contains(row.id), busy: $busy) {
                                        if !skipped.insert(row.id).inserted { skipped.remove(row.id) }
                                    }
                                }
                            } header: {
                                let layout =
                                    typeSize.isAccessibilitySize
                                    ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                                layout {
                                    Text("선택 \(chosen.count)건")
                                    if !typeSize.isAccessibilitySize { Spacer() }
                                    if expenses.count > 1 {
                                        Menu {
                                            ForEach(categories, id: \.self) { category in
                                                Button(category) { classify(expenses, category) }
                                            }
                                        } label: {
                                            Label("지출 \(expenses.count)건 분류", systemImage: "tag").frame(
                                                minHeight: 44)
                                        }.accessibilityIdentifier("bulkCategory")
                                    }
                                    Button(chosen.count == ready.count ? "전체 해제" : "전체 선택") {
                                        if chosen.count == ready.count {
                                            skipped.formUnion(ready.map(\.id))
                                        } else {
                                            skipped.subtract(ready.map(\.id))
                                        }
                                    }.frame(minHeight: 44)
                                }
                            }
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if !ready.isEmpty {
                        VStack(spacing: 6) {
                            let preview = Totals(
                                chosen.map { row in
                                    var copy = row
                                    copy.proposal = nil
                                    return copy
                                })
                            Text("선택한 거래에서 쓴 돈 \(preview.spend.won) · 들어온 돈 \(preview.income.won)").font(.footnote)
                                .monospacedDigit()
                            Button {
                                commit(chosen)
                            } label: {
                                Text(busy ? "확정하는 중" : "선택한 \(chosen.count)건 확정").font(.headline).frame(
                                    maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                                .accessibilityIdentifier("confirmProposals").disabled(chosen.isEmpty || busy)
                        }.padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        if newcomers {
                            Button("새로 온 제안도 보기") { scope = state.book.reviewScope(nil) }
                        }
                        if !photos.isEmpty {
                            Button("사진과 비교하기", systemImage: "photo.on.rectangle") { original = true }
                        }
                        ForEach(failures, id: \.self) { Text($0).font(.footnote) }
                        let remaining = items.filter { !postponed.contains($0.id) }
                        if let row = remaining.first(where: { $0.review == .duplicate }) ?? remaining.first {
                            let count = items.count
                            let total =
                                count
                                + state.book.rows.filter {
                                    ids.contains($0.id) && !$0.shadow && ($0.deleted || $0.confirmed)
                                }.count
                            HStack(spacing: 12) {
                                PocketFriend(trigger: Int64(count), mood: .learning).frame(
                                    width: 68, height: 62)
                                VStack(alignment: .leading, spacing: 7) {
                                    Text("남은 제안 \(count)건").font(.headline)
                                    ProgressView(value: Double(total - count), total: Double(total))
                                        .animation(reduced ? nil : .smooth(duration: 0.24), value: count)
                                        .accessibilityLabel("정리한 제안")
                                }
                                Button("나중에") { postponed.insert(row.id) }.frame(minHeight: 44)
                            }
                            if let bundle = NoticeBundle(row, visible: remaining),
                                !separated.contains(bundle.primary.id)
                            {
                                BundleChoice(bundle: bundle) { separated.insert(bundle.primary.id) }.id(
                                    bundle.primary.id)
                            } else {
                                SwipeProposal(
                                    row: row, prior: state.book.item(row.duplicateOf), busy: $busy,
                                    message: $message
                                )
                                .id(
                                    "\(row.id)-\(row.revision)-\(state.book.item(row.duplicateOf)?.revision ?? 0)"
                                )
                                .transition(
                                    reduced ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
                            }
                        } else {
                            Group {
                                if items.isEmpty {
                                    SceneFriend(scene: .complete)
                                } else {
                                    PocketFriend(trigger: 0, mood: .learning)
                                }
                            }.frame(width: 125, height: 118)
                            Text(items.isEmpty ? "차곡이와 함께 정리 끝!" : "미룬 제안 \(items.count)건이 남았어요").font(
                                .headline)
                            if !items.isEmpty {
                                Button("다시 확인하기") { postponed.removeAll() }.buttonStyle(.borderedProminent)
                            }
                            Button("돌아가기") { dismiss() }.buttonStyle(.bordered)
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 8)
                }
            }
        }
        .navigationTitle("거래 제안").navigationBarTitleDisplayMode(.inline)
        .onAppear { if scope == nil { scope = ids } }
        .sheet(isPresented: $original) {
            let remaining = items.filter { !postponed.contains($0.id) }
            let focus =
                listMode ? nil : (remaining.first(where: { $0.review == .duplicate }) ?? remaining.first)
            let pages = items.compactMap { $0.proposal?.page }
            OriginalCaptures(
                photos: photos, focusPage: focus?.proposal?.page ?? 1, focusY: focus?.proposal?.imageY,
                counts: Dictionary(grouping: pages, by: { $0 }).mapValues { $0.count })
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(listMode ? "한 건씩" : "목록", systemImage: listMode ? "rectangle.stack" : "list.bullet") {
                    listMode.toggle()
                    postponed.removeAll()
                }.labelStyle(.titleAndIcon).accessibilityIdentifier("toggleReviewMode").disabled(busy)
            }
        }
        .disabled(busy)
        .alert(
            "제안을 다시 확인해 주세요", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
        ) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
    private func classify(_ rows: [Entry], _ category: String) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let action = try await Store.shared.update { try $0.classifyProposals(rows, as: category) }
                await state.refresh()
                state.toast = Feedback(message: "지출 \(rows.count)건 · " + category, undo: action)
            } catch { message = error.localizedDescription }
        }
    }
    private func commit(_ rows: [Entry]) {
        guard !busy && !rows.isEmpty else { return }
        busy = true
        Task {
            do {
                let undo = try await Store.shared.update { try $0.confirm(rows) }
                await state.refresh()
                let date = rows[0].date
                state.toast = Feedback(
                    message: "\(rows.count)건 확정" + " · 정리 완료", undo: undo,
                    jump: Seoul.month(date) == state.month ? nil : date, recorded: true)
                if state.book.inbox.isEmpty
                    || !state.book.inbox.contains(where: { scope?.contains($0.id) == true })
                {
                    dismiss()
                }
            } catch {
                if case CaptureError.changed = error {
                    let identifiers = Set(rows.map(\.id))
                    try? await Store.shared.update { try $0.recheck(identifiers) }
                }
                await state.refresh()
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

private struct ProposalLine: View {
    @Environment(Wallet.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduced
    let row: Entry
    let selected: Bool
    @Binding var busy: Bool
    let toggle: () -> Void
    @State private var expanded = false
    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title2)
                    .contentTransition(reduced ? .identity : .symbolEffect(.replace)).frame(
                        width: 44, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel(row.display + (selected ? " 선택 해제" : " 선택"))
            VStack(alignment: .leading, spacing: 3) {
                if let partner = state.book.partner(row) {
                    DisclosureGroup(isExpanded: $expanded) {
                        TransferComparison(first: row, second: partner)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(state.accountLabel(row) + " → " + state.accountLabel(partner))
                            Text("내 계좌 이체 · " + row.value.won).monospacedDigit()
                            Text(row.proposalContext).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Button {
                        state.editor = row
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ViewThatFits(in: .horizontal) {
                                HStack { amount }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading) { amount }
                            }
                            Text(row.proposalContext).font(.caption).foregroundStyle(.secondary)
                            if row.excluded { Text("합계에서 뺌").font(.caption) }
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(
                            Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("제안 수정").accessibilityIdentifier("editProposal")
                    NoticeComparison(row: row)
                    RecurringChoice(row: row, busy: $busy)
                    if row.kind != .refund && row.parts == nil {
                        Menu {
                            ForEach(categories, id: \.self) { category in
                                Button(category) {
                                    var copy = row
                                    copy.category = category
                                    state.quick(copy, "분류를 바꿨어요")
                                }
                            }
                        } label: {
                            Label(row.category, systemImage: "tag").font(.subheadline).frame(minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }.swipeActions(allowsFullSwipe: false) {
            if !row.linked {
                Button("제안 지우기", role: .destructive) {
                    var copy = row
                    copy.deleted = true
                    state.quick(copy, "제안을 지웠어요")
                }
            }
        }
    }
    @ViewBuilder private var amount: some View {
        Text(row.display).font(.headline)
        Text(row.kind.rawValue + " " + row.value.won).monospacedDigit()
    }
}

private struct SwipeProposal: View {
    @Environment(Wallet.self) private var state
    @Environment(\.chagokTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    let row: Entry
    let prior: Entry?
    @Binding var busy: Bool
    @Binding var message: String?
    @GestureState private var drag: CGSize = .zero
    @State private var leaving: ProposalSwipe?
    @State private var pickingOriginal = false
    private var duplicate: Bool { row.review == .duplicate && prior != nil }
    private var canConfirm: Bool { row.selectable || (duplicate && row.simpleDuplicate) }
    private var canExclude: Bool {
        !row.linked && state.book.uniquePartner(row) == nil && (row.review != .duplicate || prior != nil)
    }
    private var left: String { duplicate ? "중복 지우기" : "제안 지우기" }
    private var right: String { duplicate ? "따로 확정" : "확정" }
    private var mint: Color { ChagokTheme.mint.ink }
    private var rose: Color { ChagokTheme.peach.ink }
    private var offset: CGFloat {
        if reduced { return 0 }
        if let leaving { return leaving == .confirm ? 460 : -460 }
        return min(165, max(-165, dx))
    }
    private var dx: CGFloat { abs(drag.width) > abs(drag.height) * 1.4 ? drag.width : 0 }
    private var direction: ProposalSwipe? {
        ProposalSwipe.direction(x: Double(dx), y: Double(drag.height))
    }
    private func allowed(_ d: ProposalSwipe) -> Bool { d == .confirm ? canConfirm : canExclude }
    private var hint: String {
        if dx == 0 {
            if row.review == .amount && row.proposal?.amountChoices != nil { return "금액을 선택하거나 직접 수정할 수 있어요" }
            if showsPresets && row.needsKindChoice { return "거래 종류를 고른 뒤 오른쪽으로 밀어 확정하세요" }
            if !canConfirm { return "먼저 내용을 확인해 주세요" }
            return canExclude ? "카드를 왼쪽이나 오른쪽으로 밀어 보세요" : "오른쪽으로 밀어 이체를 확정하세요"
        }
        let decision: ProposalSwipe = dx > 0 ? .confirm : .exclude
        if !allowed(decision) { return dx > 0 ? "먼저 내용을 확인해 주세요" : "연결 내역을 먼저 확인해 주세요" }
        return (direction == nil ? "더 밀면 " : "놓으면 ") + (dx > 0 ? right : left)
    }
    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                if dx != 0 || leaving != nil {
                    let positive = leaving.map { $0 == .confirm } ?? (dx > 0)
                    let available = positive ? canConfirm : canExclude
                    let color = positive ? mint : rose
                    RoundedRectangle(cornerRadius: 24).fill(color.opacity(direction == nil ? 0.08 : 0.18))
                    VStack(spacing: 5) {
                        Image(
                            systemName: available
                                ? (positive ? "checkmark.circle.fill" : "minus.circle.fill") : "lock.fill"
                        ).font(.title)
                        Text(available ? (positive ? right : left) : "확인 필요").font(.caption.bold())
                    }.foregroundStyle(color).frame(width: 82)
                        .frame(maxWidth: .infinity, alignment: positive ? .leading : .trailing)
                        .accessibilityHidden(true)
                }
                face
                    .rotationEffect(.degrees(reduced ? 0 : max(-5, min(5, Double(dx) / 28))))
                    .offset(x: offset)
                    .opacity(leaving == nil ? 1 : 0)
                    .animation(reduced ? nil : .spring(duration: 0.26, bounce: 0.18), value: dx == 0)
                    .animation(reduced ? nil : .easeOut(duration: 0.16), value: leaving)
            }
            .sensoryFeedback(.selection, trigger: direction) { _, next in next.map(allowed) ?? false }
            Text(hint).font(.subheadline.weight(.medium))
                .foregroundStyle(dx == 0 ? Color.secondary : dx > 0 ? mint : rose)
                .accessibilityHidden(true)
            if canConfirm || canExclude {
                let layout =
                    typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    if canExclude {
                        Button {
                            decide(.exclude)
                        } label: {
                            Label(left, systemImage: "arrow.left").frame(maxWidth: .infinity, minHeight: 32)
                        }.tint(rose).buttonStyle(.bordered).accessibilityIdentifier("swipeExclude")
                            .accessibilityHint("이 제안만 지워요")
                    }
                    if canConfirm {
                        Button {
                            decide(.confirm)
                        } label: {
                            HStack {
                                Text(right)
                                Image(systemName: "arrow.right")
                            }.frame(maxWidth: .infinity, minHeight: 32)
                        }.tint(Color(red: 0.06, green: 0.43, blue: 0.35)).foregroundStyle(.white)
                            .buttonStyle(.borderedProminent).accessibilityIdentifier("swipeConfirm")
                            .accessibilityHint(duplicate ? "기존 내역은 그대로 두고 다른 거래로 기록해요" : "한 건을 기록해요")
                    }
                }.buttonBorderShape(.capsule).font(.headline)
            }
            controls
        }
    }

    private var summary: some View {
        VStack(spacing: 12) {
            if duplicate {
                Label("같은 거래인가요?", systemImage: "square.on.square").foregroundStyle(theme.ink).font(.headline)
            } else {
                CategoryStamp(name: row.kind == .expense ? row.category : row.kind.rawValue, size: 48)
            }
            Text(row.display).font(.title3.bold()).multilineTextAlignment(.center)
            Text(row.amount?.won ?? "금액 확인 필요").font(.largeTitle.bold()).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("proposalAmount")
            let metadata = [
                showsPresets ? "" : row.kind.rawValue, row.kind == .expense ? row.displayCategory : "",
                row.method, row.excluded ? "합계에서 뺌" : "",
            ].filter { !$0.isEmpty }
            if !metadata.isEmpty { Text(metadata.joined(separator: " · ")).font(.subheadline) }
            Divider()
            if duplicate, let prior {
                detail("이 제안", row)
                detail(prior.confirmed ? "기록됨" : "기존 제안", prior)
                Text(prior.confirmed ? "이 제안을 지워도 기존 기록은 남아요." : "이 제안을 지워도 먼저 온 제안은 남아요.").font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(row.proposalContext).font(.subheadline).foregroundStyle(.secondary)
                if let partner = state.book.partner(row) {
                    Text(state.accountLabel(row) + " → " + state.accountLabel(partner))
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(swipeGesture)
        .accessibilityElement(children: .combine).accessibilityIdentifier("proposalCard")
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 15, coordinateSpace: .global)
            .updating($drag) { value, shift, _ in shift = value.translation }
            .onEnded { value in
                if let d = ProposalSwipe.direction(
                    x: Double(value.translation.width), y: Double(value.translation.height)),
                    allowed(d)
                {
                    decide(d)
                }
            }
    }

    private var face: some View {
        VStack(spacing: 10) {
            summary
            if showsPresets {
                NoticeComparison(row: row).simultaneousGesture(swipeGesture)
                if duplicate, let prior {
                    NoticeComparison(row: prior).simultaneousGesture(swipeGesture)
                    Text(row.duplicateReason(prior)).font(.footnote.bold())
                    if prior.selectable && prior.kind == .expense && row.kind == .expense
                        && !row.key.isEmpty && row.key != prior.key
                    {
                        Button("먼저 온 제안에 ‘" + row.merchant + "’ 사용") {
                            let current = row
                            state.transferAction("먼저 온 제안의 이름을 바꿨어요") {
                                try $0.useDuplicateName(current, prior: prior)
                            }
                        }.frame(minHeight: 44)
                    }
                }
                if row.proposal?.personal == true {
                    Label("내가 정한 규칙 적용", systemImage: "person.crop.circle").font(.caption)
                }
                if row.proposal?.assisted == true {
                    Label("이 iPhone의 AI가 도와줬어요", systemImage: "sparkles")
                        .font(.caption).foregroundStyle(theme.ink)
                }
                if row.review == .amount, let options = row.proposal?.amountChoices {
                    amountChoices(options)
                }
                presets
                if let note = state.book.reviewNote(row) {
                    Label(note, systemImage: "info.circle").font(.subheadline)
                }
                if row.parts != nil {
                    Button("품목별 분류 수정") { state.editor = row }
                } else if let hint = state.book.pattern(for: row) {
                    Button(hint.label) {
                        let snapshot = row
                        state.transferAction("이번 제안에 반영했어요") { try $0.usePattern(hint, for: snapshot) }
                    }.buttonStyle(.bordered).disabled(busy)
                } else {
                    RelatedCategory(row: row).disabled(busy)
                }
                if let rule = row.correction {
                    Button {
                        let current = row
                        state.transferAction("확정할 때 규칙을 반영해요") { try $0.rememberOnConfirmation(current) }
                    } label: {
                        Label(
                            "다음에도 " + rule.category + "로 · " + rule.scope,
                            systemImage: row.proposal?.optedIn == true ? "checkmark.circle.fill" : "circle"
                        )
                        .font(.footnote).frame(minHeight: 44)
                    }.disabled(busy)
                }
            }
            RecurringChoice(row: row, busy: $busy)
        }.padding(16).frame(maxWidth: .infinity, minHeight: 235)
            .background(
                LinearGradient(
                    colors: [theme.wash, Color(uiColor: .secondarySystemGroupedBackground)], startPoint: .top,
                    endPoint: .bottom), in: RoundedRectangle(cornerRadius: 24)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24).strokeBorder(
                    dx == 0 ? theme.ink.opacity(0.14) : (dx > 0 ? mint : rose),
                    lineWidth: direction == nil ? 1 : 3)
            )
    }
    private var showsPresets: Bool {
        !row.linked && state.book.uniquePartner(row) == nil
    }
    private func amountChoices(_ options: [Int64]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("실제 거래 금액을 골라 주세요").font(.subheadline.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 118))]) {
                ForEach(options, id: \.self) { value in
                    Button {
                        let snapshot = row
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                let change = try await Store.shared.update {
                                    try $0.pickAmount(value, for: snapshot)
                                }
                                state.toast = Feedback(message: value.won + " 선택", undo: change)
                            } catch { message = error.localizedDescription }
                            await state.refresh()
                        }
                    } label: {
                        VStack {
                            Text(value.won).monospacedDigit()
                            if row.proposal?.suggestedAmount == value { Text("AI 추천").font(.caption) }
                        }.frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered).accessibilityIdentifier("amountChoice-\(value)")
                }
            }
        }
    }
    private var purpose: String? {
        if row.needsKindChoice {
            if let match = state.book.settlementEvidence(row) {
                return "\(Seoul.text(match.date,"M월 d일")) \(match.display) \(match.value.won) 결제와 관련된 정산인가요?"
            }
            if let previous = state.book.previousPurpose(row) {
                return "같은 상대와 금액을 지난번에는 ‘" + previous.rawValue + "’로 기록했어요"
            }
            if let kind = row.proposal?.suggestedKind {
                return "AI 추천 · " + kind.rawValue + "  맞는 종류를 골라 주세요"
            }
            switch row.review {
            case .incoming: return "어떤 입금인가요?"
            case .transfer: return "어떤 송금인가요?"
            default: return "거래 종류를 골라 주세요"
            }
        }
        switch row.kind {
        case .transfer: return "내 계좌 이체 · 합계에 넣지 않아요"
        case .settlement: return "함께 쓴 돈을 나눠 낸 거래예요. 합계에 넣지 않아요"
        default: return nil
        }
    }
    private var presets: some View {
        VStack(spacing: 6) {
            let count = typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 3 : 5
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 4), count: count),
                spacing: 4
            ) {
                ForEach(Kind.allCases, id: \.self) { kind in
                    let selected = !row.needsKindChoice && row.kind == kind
                    Button {
                        choose(kind)
                    } label: {
                        Text(kind.rawValue).font(.subheadline.weight(selected ? .bold : .medium))
                            .foregroundStyle(selected ? theme.ink : Color.primary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                selected ? theme.wash : Color.clear, in: RoundedRectangle(cornerRadius: 12)
                            )
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 12).strokeBorder(theme.ink, lineWidth: 1.5)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(kind == .transfer ? "내 계좌 이체" : kind.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint("확정하기 전까지는 제안만 바뀌어요.")
                    .accessibilityIdentifier("preset-" + kind.rawValue)
                }
            }
            if let purpose {
                Text(purpose).font(.subheadline.weight(.medium))
            }
            if row.kind == .refund && row.value > 0 {
                Button {
                    pickingOriginal = true
                } label: {
                    if let base = state.book.item(row.original) {
                        Text(
                            "처음 결제 · " + base.display + " · " + Seoul.text(base.date, "M월 d일") + " · "
                                + base.value.won)
                        Image(systemName: "chevron.down")
                    } else {
                        Label("처음 결제한 내역 찾기", systemImage: "magnifyingglass")
                    }
                }.font(.subheadline).controlSize(.large).buttonStyle(.borderless)
                    .accessibilityIdentifier("presetOriginal")
            }
        }
        .disabled(busy || leaving != nil)
        .sheet(isPresented: $pickingOriginal) {
            OriginalPicker(row: row, amount: row.amount) { base in
                apply(.refund, original: base)
            }
        }
    }
    private func choose(_ kind: Kind) {
        guard !busy, leaving == nil else { return }
        if kind == .refund && row.value > 0 {
            if row.kind != .refund, let base = state.book.suggestedOriginal(for: row) {
                apply(.refund, original: base)
            } else {
                pickingOriginal = true
            }
        } else if row.kind != kind || row.needsKindChoice {
            apply(kind)
        }
    }
    private func apply(_ kind: Kind, original: Entry? = nil) {
        guard !busy, leaving == nil else { return }
        let snapshot = row
        busy = true
        Task {
            defer { busy = false }
            do {
                let change = try await Store.shared.update {
                    try $0.pickKind(kind, for: snapshot, original: original)
                }
                await state.refresh()
                state.toast = Feedback(message: "제안한 종류 · " + kind.rawValue, undo: change)
            } catch {
                await state.refresh()
                message = error.localizedDescription
            }
        }
    }
    private func detail(_ name: String, _ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name + " · " + entry.proposalContext).font(.caption).foregroundStyle(.secondary)
            Text(entry.display + "  " + (entry.amount?.won ?? "금액 확인 필요")).font(.subheadline.bold())
                .monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var controls: some View {
        if let partner = state.book.partner(row) ?? state.book.uniquePartner(row) {
            TransferComparison(first: row, second: partner).id(partner.id)
        } else if !canConfirm && !duplicate {
            if row.waiting && !state.book.matches(row).isEmpty {
                DisclosureGroup("내 계좌 사이에 오간 돈인지 확인") {
                    ForEach(state.book.matches(row)) { other in TransferComparison(first: row, second: other)
                    }
                }
            }
            if row.needsKindChoice || row.review == .refund || row.proposal?.amountChoices != nil {
                if let notes = row.proposal?.warnings.filter({ !Entry.kindWarnings.contains($0) }),
                    !notes.isEmpty
                {
                    Text(notes.joined(separator: " · ")).font(.footnote)
                }
                Button("수정", systemImage: "pencil") { state.editor = row }
                    .frame(minHeight: 44).accessibilityIdentifier("editProposal")
            } else {
                ReviewLine(row: row, compact: true)
            }
        } else {
            if let notes = row.proposal?.warnings, !notes.isEmpty {
                Text(notes.joined(separator: " · ")).font(.footnote)
            }
            HStack(spacing: 24) {
                Button(duplicate && !canConfirm ? "다른 거래로 수정" : "수정", systemImage: "pencil") {
                    state.editor = row
                }
                .frame(minHeight: 44).accessibilityIdentifier("editProposal")
                if row.selectable && row.kind == .expense && row.parts == nil {
                    Menu {
                        ForEach(categories, id: \.self) { category in
                            Button(category) {
                                var copy = row
                                copy.category = category
                                state.quick(copy, "분류를 바꿨어요")
                            }
                        }
                    } label: {
                        Label(row.category + " 변경", systemImage: "tag").frame(minHeight: 44)
                    }
                }
            }
        }
    }
    private func decide(_ d: ProposalSwipe) {
        guard !busy, leaving == nil, allowed(d) else { return }
        busy = true
        if reduced {
            persist(d)
            return
        }
        withAnimation(.easeOut(duration: 0.16), completionCriteria: .logicallyComplete) {
            leaving = d
        } completion: {
            persist(d)
        }
    }
    private func persist(_ d: ProposalSwipe) {
        let snapshot = row
        let reference = prior
        let label =
            d == .exclude
            ? (duplicate ? "겹친 제안을 지웠어요" : "제안을 지웠어요") : (duplicate ? "다른 거래로 기록했어요" : "1건을 기록했어요")
        Task {
            defer {
                busy = false
                leaving = nil
            }
            do {
                let action = try await Store.shared.update {
                    try $0.swipe(d, row: snapshot, prior: reference)
                }
                await state.refresh()
                state.toast = Feedback(
                    message: label, undo: action,
                    jump: d == .confirm && Seoul.month(snapshot.date) != state.month ? snapshot.date : nil,
                    recorded: d == .confirm)
            } catch {
                if case CaptureError.changed = error {
                    try? await Store.shared.update { try $0.recheck([snapshot.id]) }
                }
                await state.refresh()
                message = error.localizedDescription
            }
        }
    }
}

private struct RelatedCategory: View {
    @Environment(Wallet.self) private var state
    let row: Entry
    @State private var match: Correction?
    var body: some View {
        let options = state.book.aliasOptions(row)
        VStack(spacing: 0) {
            if let match, options.contains(match) {
                Button("‘" + match.original + "’처럼 " + match.category + "로 변경") {
                    let snapshot = row
                    state.transferAction("이 제안의 분류를 바꿨어요") {
                        try $0.useSimilarCategory(match, for: snapshot)
                    }
                }.font(.footnote).frame(minHeight: 44)
            }
        }.task(id: row) {
            match = nil
            guard !options.isEmpty else { return }
            if let nearby = options.first(where: { rule in
                var original = row
                original.merchant = rule.original
                return row.related(to: original)
            }) {
                match = nearby
                return
            }
            let result = await DeviceAssistant.similarName(row.merchant, among: options.map(\.original))
            if !Task.isCancelled, let result { match = options.first { $0.original == result } }
        }
    }
}
