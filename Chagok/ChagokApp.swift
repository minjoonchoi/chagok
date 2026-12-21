import Combine
import SwiftUI

@main struct ChagokApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.locale, Locale(identifier: "ko_KR"))
                .environment(\.calendar, Seoul.calendar)
                .environment(\.timeZone, Seoul.calendar.timeZone)
                .onOpenURL { SheetTransfer.handleCallback($0) }
        }
    }
}

struct Feedback: Identifiable {
    let id = UUID()
    let message: String
    var undo: Reversal?
    var jump: Date?
    var recorded = false
}

@MainActor @Observable final class Wallet {
    var book = Ledger()
    var variableBills = [FlexibleBill]()
    var recurring = RecurringPayments()
    var month = Seoul.month(Date())
    var calendarDay: Date?
    var tab = 0
    var editor: Entry?
    var filter = Filter()
    var analysis = Filter()
    var toast: Feedback?
    var problem: String?
    var loaded = false
    var clock = Date()
    var historyPath = NavigationPath()
    var key: String { Seoul.text(month, "yyyy-MM") }

    func refresh() async {
        do {
            let next = try await Store.shared.read()
            if Date() >= Seoul.offset(clock, 1) && month == Seoul.month(clock) {
                month = Seoul.month(Date())
            }
            let now = Date()
            if !loaded || next.rows != book.rows || next.rows.contains(where: { $0.date > clock && $0.date <= now }) {
                recurring = RecurringPayments(next.rows, now: now)
                variableBills = FlexibleBill.find(next, now: now)
            }
            clock = now
            book = next
            loaded = true
        } catch { problem = LedgerError.storage.rawValue }
    }
    func save(_ row: Entry, remember: Bool? = nil, message: String = "저장했어요") async throws {
        let old = book
        let isProposal = row.proposal != nil || old.item(row.id)?.confirmed == false
        let action = try await Store.shared.update { ledger in
            if isProposal { return try ledger.revise(row, remember: remember) }
            return try ledger.edit(row, remember: remember ?? false)
        }
        await refresh()
        if isProposal {
            toast = Feedback(message: message, undo: action)
            return
        }
        let jump = !row.deleted && Seoul.month(row.date) != month
        if !row.deleted && !jump && old.item(row.id)?.date != row.date {
            calendarDay = Seoul.calendar.startOfDay(for: row.date)
        }
        toast = Feedback(
            message: (jump ? Seoul.text(row.date, "M월") + "에 기록했어요" : message),
            undo: action, jump: jump ? row.date : nil,
            recorded: !row.deleted && old.item(row.id) == nil)
    }
    func quick(_ row: Entry, _ message: String) {
        Task {
            do { try await save(row, message: message) } catch { problem = error.localizedDescription }
        }
    }
    func configure(_ change: @escaping @Sendable (inout Preferences) -> Void) async throws {
        try await Store.shared.update { change(&$0.prefs) }
        await refresh()
        toast = Feedback(message: "설정을 저장했어요")
    }
    func undo(_ action: Reversal) {
        toast = nil
        Task {
            do {
                try await Store.shared.update { try $0.undo(action) }
                await refresh()
            } catch { problem = error.localizedDescription }
        }
    }
}

struct RootView: View {
    @AppStorage("haru.theme") private var theme = ChagokTheme.peach
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var state = Wallet()
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var speaking
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TabView(selection: $state.tab) {
            Tab("내역", systemImage: "list.bullet.rectangle", value: 0) {
                NavigationStack(path: $state.historyPath) { HistoryView() }
            }
            Tab("분석", systemImage: "chart.bar", value: 1) {
                NavigationStack { AnalysisView() }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let info = state.toast {
                HStack {
                    if !typeSize.isAccessibilitySize {
                        if info.recorded {
                            SceneFriend(scene: .recorded).frame(width: 42, height: 40).id(info.id)
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.ink)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(info.message).font(.subheadline)
                    Spacer()
                    if let date = info.jump {
                        Button("보기") {
                            state.filter = Filter()
                            state.month = Seoul.month(date)
                            state.calendarDay = Seoul.calendar.startOfDay(for: date)
                            state.historyPath = NavigationPath()
                            state.tab = 0
                            state.toast = nil
                        }
                    }
                    if let reversal = info.undo { Button("실행 취소") { state.undo(reversal) } }
                    Button("닫기", systemImage: "xmark") { state.toast = nil }.labelStyle(.iconOnly).frame(
                        minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless).padding(.horizontal).frame(minHeight: 50)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)).padding(.horizontal, 10)
                .transition(reduced ? .identity : .move(edge: .bottom).combined(with: .opacity))
                .task(id: info.id) {
                    guard !speaking else { return }
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled && state.toast?.id == info.id { state.toast = nil }
                }
            }
        }
        .animation(reduced ? nil : .smooth(duration: 0.22), value: state.toast?.id)
        .sheet(item: $state.editor) { entry in EntryEditor(entry: entry) }
        .environment(state)
        .environment(\.chagokTheme, theme)
        .tint(theme.ink)
        .fontDesign(.rounded)
        .alert(
            "확인이 필요해요",
            isPresented: Binding(get: { state.problem != nil }, set: { if !$0 { state.problem = nil } })
        ) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(state.problem ?? "")
        }
        .task(id: phase) {
            if phase == .background { await Store.shared.discardCache() }
            guard phase == .active else { return }
            await state.refresh()
            // Retry a bounded set of untouched notification drafts after a suspended intent.
            if DeviceAssistant.available {
                let inbox = state.book.inbox.sorted { $0.received > $1.received }
                for input in await DeviceAssistant.shared.pending(inbox) {
                    guard !Task.isCancelled else { return }
                    if state.editor?.id != input.id, state.book.item(input.id)?.revision == input.revision {
                        await DeviceAssistant.shared.enrich(input)
                    }
                }
            }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                await state.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ledgerChanged).receive(on: RunLoop.main)) { _ in
            guard phase == .active else { return }
            Task { await state.refresh() }
        }
    }
}

#if DEBUG
    #Preview("내역") {
        NavigationStack { HistoryView() }.environment(previewWallet())
    }
    #Preview("분석 · 다크") {
        NavigationStack { AnalysisView() }.environment(previewWallet()).preferredColorScheme(.dark)
    }
    @MainActor func previewWallet() -> Wallet {
        let w = Wallet()
        w.book = (try? Ledger.demo()) ?? Ledger()
        w.recurring = RecurringPayments(w.book.rows)
        w.loaded = true
        return w
    }
#endif
