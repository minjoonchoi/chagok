import SwiftUI

struct HistoryView: View {
    @Environment(Wallet.self) private var state
    @AppStorage("haru.setup.attempts") private var attempts = Data()
    @Environment(\.chagokTheme) private var theme
    @State private var searching = false
    @State private var interpreting = false
    @State private var change: EditRequest?
    @State private var editError: String?
    @State private var queryError = false
    @State private var calendarMode = false
    var body: some View {
        @Bindable var model = state
        let command = EditRequest.isCommand(state.filter.query)
        let displayed = state.book.list(state.month, state.filter, now: state.clock)
        let pending = state.book.questions.count
        ScrollViewReader { proxy in
            List {
                if !state.loaded {
                    ProgressView("내역을 불러오고 있어요")
                } else {
                    Picker("내역 보기", selection: $calendarMode) {
                        Text("목록").tag(false)
                        Text("달력").tag(true)
                    }
                    .pickerStyle(.segmented).accessibilityIdentifier("historyLayout").id("historyLayout")
                    .listRowSeparator(.hidden)
                    if !calendarMode && !searching && !state.filter.active {
                        LedgerSummary(pulse: state.book.pulse(state.month, now: state.clock))
                            .listRowSeparator(.hidden)
                    }
                    if pending > 0 {
                        NavigationLink {
                            InboxView()
                        } label: {
                            Label("거래 제안 \(pending)건 · 확인하기", systemImage: "tray.full")
                                .font(.subheadline.weight(.medium)).foregroundStyle(theme.ink)
                        }.accessibilityIdentifier("reviewLink")
                    }
                    if !searching && !state.filter.active
                        && (!state.recurring.suggestions.isEmpty || !state.variableBills.isEmpty)
                    {
                        NavigationLink {
                            RecurringView()
                        } label: {
                            Label(
                                "정기결제 제안 \(state.recurring.suggestions.count + state.variableBills.count)개",
                                systemImage: "repeat"
                            )
                            .font(.subheadline.weight(.medium)).foregroundStyle(theme.ink)
                        }.accessibilityIdentifier("recurringReview")
                    }
                    if state.filter.active || (searching && !calendarMode) {
                        if !state.filter.query.isEmpty {
                            Button {
                                applyWords()
                            } label: {
                                Label(
                                    interpreting ? "조건 확인 중…" : (command ? "바뀔 내용 확인" : "문장으로 검색"),
                                    systemImage: "text.magnifyingglass"
                                )
                                .frame(minHeight: 44)
                            }.disabled(interpreting).accessibilityIdentifier("interpretSearch")
                        }
                        if let editError { Text(editError).font(.footnote) }
                        if queryError {
                            Text("조건을 읽지 못했어요. ‘지난달 주말 식비’처럼 입력해 보세요.").font(.footnote)
                        }
                        if !state.filter.labels.isEmpty {
                            Text(state.filter.labels.joined(separator: " · ")).font(.footnote)
                                .accessibilityIdentifier("activeConditions")
                        }
                        if !command {
                            HStack {
                                let sum = Totals(displayed, include: state.filter.excluded == true)
                                VStack(alignment: .leading) {
                                    Text("검색 결과 \(displayed.count)건").bold()
                                    Text("쓴 돈 \(sum.spend.won) · 들어온 돈 \(sum.income.won)").font(.caption)
                                    if state.filter.excluded == true { Text("합계에서 뺀 거래끼리만 더했어요").font(.caption) }
                                }
                                Spacer()
                                Button("조건 지우기") {
                                    state.filter = Filter()
                                    searching = false
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                    if command {
                        Text("입력한 문장만 적용해요. 기간을 생략하면 선택한 달을 확인해요.").font(.footnote).foregroundStyle(
                            .secondary)
                    } else if calendarMode {
                        CalendarHistory(selection: $model.calendarDay, displayed: displayed) {
                            proxy.scrollTo("calendarDetails")
                        }
                    } else if displayed.isEmpty {
                        if state.filter.active || searching {
                            ContentUnavailableView(
                                "일치하는 거래가 없어요", systemImage: "magnifyingglass",
                                description: Text("검색어나 조건을 바꿔 보세요."))
                        } else if !state.book.rows.contains(where: { !$0.deleted }) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("차곡이와 첫 거래를 기록해 볼까요?").font(.title3.bold())
                                Text("알림을 연결하면 거래 제안을 모아 드려요.").foregroundStyle(.secondary)
                                Button("직접 기록하기") {
                                    state.editor = Entry(author: state.book.prefs.author, date: Date())
                                }
                                .buttonStyle(.bordered).controlSize(.large)
                            }.padding(.vertical)
                            if state.book.prefs.lastInput == nil {
                                NavigationLink(attempts.isEmpty ? "결제 알림으로 제안 받기" : "알림 연결 이어가기") {
                                    SetupView()
                                }.accessibilityIdentifier("setupEntry")
                            }
                        } else if pending > 0 {
                            Text("제안을 확정하면 이곳에 거래가 보여요.").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            ContentUnavailableView(
                                "이달은 아직 비어 있어요", systemImage: "calendar",
                                description: Text("다른 달을 선택하거나 거래를 추가하세요."))
                        }
                    } else {
                        DayGroups(rows: displayed, include: state.filter.excluded == true)
                    }
                }
            }
            .listStyle(.plain)
            .onChange(of: state.filter) {
                queryError = false
                if state.filter.active { state.calendarDay = nil }
            }
            .onChange(of: state.month) {
                if calendarMode { proxy.scrollTo("historyLayout", anchor: .top) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    SettingsView()
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("설정")
            }
            ToolbarItem(placement: .principal) { MonthControl() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("거래 종류", selection: $model.filter.kind) {
                        Text("모든 거래").tag(Kind?.none)
                        ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    Picker("분류", selection: $model.filter.category) {
                        Text("모든 분류").tag(String?.none)
                        ForEach(categories, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Picker("합계 포함 여부", selection: $model.filter.excluded) {
                        Text("전체 거래").tag(Bool?.none)
                        Text("합계에 들어간 거래").tag(Optional(false))
                        Text("합계에서 뺀 거래").tag(Optional(true))
                    }
                    Toggle("주말만", isOn: $model.filter.weekendOnly)
                    Toggle("배달만", isOn: $model.filter.deliveryOnly)
                    Toggle("식대 숨기기", isOn: $model.filter.omitMealAllowance)
                    Toggle("지출과 환불만", isOn: $model.filter.spendingOnly)
                    if state.filter.minimum != nil || state.filter.maximum != nil {
                        Button("금액 제한 해제") {
                            state.filter.minimum = nil
                            state.filter.maximum = nil
                        }
                    }
                    if state.filter.fixed != nil {
                        Button("고정비·변동비 모두") { state.filter.fixed = nil }
                    }
                    Button("조건 지우기") { state.filter = Filter() }
                } label: {
                    Image(
                        systemName: state.filter.active
                            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("조건 선택")
            }
        }
        .searchable(
            text: $model.filter.query, isPresented: $searching,
            placement: .navigationBarDrawer(displayMode: .automatic), prompt: "사용처 검색 또는 ‘티머니를 변동비로 변경’"
        )
        .onChange(of: state.filter.query) {
            editError = nil
            queryError = false
        }
        .sheet(item: $change) { request in
            ChangePreview(request: request) {
                state.filter = Filter()
                searching = false
            }
        }
        .modifier(AddBar())
    }
    private func applyWords() {
        let before = state.filter
        let month = state.month
        let now = state.clock
        let text = before.query
        guard !interpreting else { return }
        if EditRequest.isCommand(text) {
            editError = nil
            do {
                change = try EditRequest(text, book: state.book, selected: month, now: now)
            } catch RequestError.unclear where text.contains("분류") && KoreanInput.safe(text) {
                interpreting = true
                Task {
                    defer { interpreting = false }
                    let hint = await DeviceAssistant.interpret(text)
                    guard state.filter == before, state.month == month else { return }
                    do {
                        change = try EditRequest(
                            text, book: state.book, selected: month, now: now, hint: hint)
                    } catch { editError = error.localizedDescription }
                }
            } catch { editError = error.localizedDescription }
            return
        }
        guard let local = KoreanInput.search(text, month: month, now: now) else {
            queryError = true
            return
        }
        interpreting = true
        Task {
            defer { interpreting = false }
            var result = local
            if !local.filter.query.isEmpty && local.filter.category == nil
                && !state.book.rows.contains(where: {
                    $0.confirmed && $0.merchant.localizedCaseInsensitiveContains(local.filter.query)
                }),
                let choice = await DeviceAssistant.interpret(text),
                let improved = KoreanInput.search(text, month: month, now: now, hint: choice)
            {
                result = improved
            }
            guard state.filter == before, state.month == month, !Task.isCancelled else { return }
            state.month = result.month
            state.filter = result.filter
        }
    }
}

struct ReviewLine: View {
    @Environment(Wallet.self) private var state
    let row: Entry
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let notes = row.proposal?.warnings, !notes.isEmpty {
                Text(notes.joined(separator: " · ")).font(.subheadline.bold())
            }
            if row.review == .duplicate, let prior = state.book.item(row.duplicateOf) {
                Text("같은 거래인가요?").font(.headline)
                Text(row.duplicateReason(prior)).font(.subheadline)
                Text("같은 거래라면 먼저 들어온 내역을 남겨요. 다른 거래라면 두 건을 각각 처리해요.").font(.footnote)
                ViewThatFits {
                    HStack(alignment: .top) {
                        compare(prior)
                        Divider()
                        compare(row)
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) {
                        compare(prior)
                        Divider()
                        compare(row)
                    }
                }
                HStack {
                    Button("같은 거래") { remove() }.buttonStyle(.borderedProminent)
                    Button("다른 거래") {
                        if row.proposal?.warnings.isEmpty == false || row.key.isEmpty {
                            state.editor = row
                        } else if let move = row.move {
                            var copy = row
                            copy.review = move.incoming ? .incoming : .transfer
                            copy.duplicateOf = nil
                            state.quick(copy, "두 거래를 따로 남겼어요")
                        } else if row.kind == .refund || row.amount == nil || row.kind == .transfer
                            || row.kind == .income
                        {
                            state.editor = row
                        } else {
                            accept(row.kind)
                        }
                    }
                }
            } else {
                if !compact { Text(row.display + "  " + (row.amount?.won ?? "금액 확인 필요")).font(.headline) }
                if row.proposal?.warnings.isEmpty != false {
                    switch row.review {
                    case .transfer, .incoming:
                        Text(row.review == .incoming ? "어떤 입금인가요?" : "어떤 송금인가요?")
                        ViewThatFits {
                            HStack { options }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading) { options }
                        }
                    case .refund: Text("어떤 결제를 취소했나요?")
                    case .merchant: Text("어디에서 썼나요?")
                    case .amount: Text("금액이 얼마인가요?")
                    default: Text("제안을 눌러 내용을 확인해 주세요.")
                    }
                }
            }
            HStack {
                Button(row.kind == .refund ? "처음 결제한 내역 찾기" : "직접 수정") { state.editor = row }
                Spacer()
                if !compact { Button("제안 지우기", role: .destructive) { remove() } }
            }.buttonStyle(.borderless).font(.subheadline)
        }.buttonStyle(.bordered).controlSize(.large).padding(.vertical, 4)
    }
    @ViewBuilder private var options: some View {
        Button(row.review == .incoming ? "수입" : "지출") { accept(row.review == .incoming ? .income : .expense) }
        Button("내 계좌 이체") { accept(.transfer) }
        Button("정산") { accept(.settlement) }
    }
    private func compare(_ item: Entry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.source + " · " + Seoul.text(item.date, "M.d HH:mm")).font(.caption).foregroundStyle(
                .secondary)
            if let account = item.move?.account { Text(account).font(.caption) }
            Text(item.display)
            Text(item.value.won).bold().monospacedDigit()
        }
    }
    private func accept(_ kind: Kind) {
        var entry = row
        entry.review = .ready
        entry.kind = kind
        entry.duplicateOf = nil
        state.quick(entry, "확정할 준비가 됐어요")
    }
    private func remove() {
        var entry = row
        entry.deleted = true
        state.quick(entry, "제안을 지웠어요")
    }
}
