import SwiftUI
import UIKit

private final class FocusedField: UITextField {
    var requestFocus = false
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, requestFocus else { return }
        requestFocus = false
        DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
    }
}

// Keep the caret after the same number of digits when separators move.
struct WonField: UIViewRepresentable {
    @Binding var digits: String
    var focus = true
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextField {
        let field = FocusedField()
        field.keyboardType = .numberPad
        field.placeholder = "0"
        field.accessibilityLabel = "금액"
        field.accessibilityIdentifier = "won"
        field.delegate = context.coordinator
        field.adjustsFontForContentSizeCategory = true
        field.font = UIFontMetrics(forTextStyle: .title1).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 29, weight: .semibold))
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.requestFocus = focus
        return field
    }
    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        let value = Int64(digits)?.comma ?? digits
        if uiView.text != value { uiView.text = value }
    }
    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: WonField
        init(_ parent: WonField) { self.parent = parent }
        func textField(
            _ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString raw: String
        ) -> Bool {
            let text = field.text ?? ""
            let replacement = raw.filter { $0.isASCII && $0.isNumber }
            if !raw.isEmpty && replacement.isEmpty { return false }
            var edit = range
            guard let r = Range(edit, in: text) else { return false }
            if raw.isEmpty && text[r] == "," && range.location > 0 {
                edit.location -= 1
                edit.length += 1
            }
            guard let span = Range(edit, in: text) else { return false }
            let count = text[..<span.lowerBound].filter(\.isNumber).count + replacement.count
            let digits = String(
                text.replacingCharacters(in: span, with: replacement).filter(\.isNumber).prefix(20))
            let formatted = Int64(digits)?.comma ?? digits
            parent.digits = Int64(digits).map { String($0) } ?? digits
            field.text = formatted
            var offset = 0
            var seen = 0
            for ch in formatted {
                if seen >= count { break }
                if ch.isNumber { seen += 1 }
                offset += 1
            }
            if let pos = field.position(from: field.beginningOfDocument, offset: offset) {
                field.selectedTextRange = field.textRange(from: pos, to: pos)
            }
            return false
        }
    }
}

struct EntryEditor: View {
    @Environment(Wallet.self) private var state
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    @State private var row: Entry
    @State private var splitting = false
    @State private var digits: String
    @Environment(\.chagokTheme) private var theme
    @State private var expanded = false
    @State private var line = ""
    @State private var reading = false
    @State private var inputMessage = ""
    @State private var remember = false
    @State private var saving = false
    @State private var error: String?
    @State private var discard = false
    @State private var deleting = false
    @State private var refunding = false
    @State private var selectedCategory = false
    @State private var typedMethod = false
    @State private var findOriginal = false
    @FocusState private var merchantFocus: Bool

    init(entry: Entry) {
        self.entry = entry
        _expanded = State(initialValue: entry.proposal?.warnings.contains("날짜 확인") == true)
        _remember = State(initialValue: entry.proposal?.optedIn == true)
        _row = State(initialValue: entry)
        _digits = State(initialValue: entry.amount.map { String($0) } ?? "")
    }
    private var proposed: Bool { entry.proposal != nil || (existing && !entry.confirmed) }
    private var existing: Bool { state.book.item(row.id) != nil }
    private var dirty: Bool {
        !line.isEmpty || row != entry || digits != (entry.amount.map { String($0) } ?? "")
            || remember != (entry.proposal?.optedIn == true)
    }
    private var balanced: Bool {
        var copy = row
        copy.amount = Int64(digits)
        return copy.validParts
    }
    private var valid: Bool {
        guard let n = Int64(digits) else { return false }
        return n > 0 && n <= .limit
    }
    private var suggestions: [Entry] {
        var used = Set<String>()
        return Array(
            state.book.rows.filter { $0.confirmed && !$0.merchant.isEmpty && $0.kind == row.kind }
                .sorted { $0.date > $1.date }.filter { used.insert($0.key).inserted }.prefix(6))
    }

    var body: some View {
        NavigationStack {
            Form {
                if proposed {
                    Section {
                        Text(entry.proposalContext).font(.footnote)
                        NoticeComparison(row: entry)
                        if entry.review == .duplicate { Text("수정하면 다른 거래로 확인해요.").font(.footnote) }
                        if let notes = entry.proposal?.warnings, !notes.isEmpty {
                            Text(notes.joined(separator: " · ")).font(.footnote.bold())
                        }
                    } footer: {
                        Text("적용 후 거래 제안에서 확정해 주세요.")
                    }
                }
                Section {
                    HStack {
                        WonField(
                            digits: $digits,
                            focus: !existing || row.amount == nil
                                || (proposed
                                    && (row.review == .amount
                                        || (row.review == .ready && row.proposal?.warnings.isEmpty == true
                                            && row.kind != .refund)))
                        ).frame(minHeight: 54)
                            .id(row.id)
                        Text("원").font(.title2.bold()).foregroundStyle(theme.ink)
                    }.listRowBackground(theme.wash)
                    if !valid && !digits.isEmpty {
                        Text(LedgerError.amount.rawValue).font(.footnote).foregroundStyle(.red)
                    }
                    if !existing && !proposed && row.kind != .refund {
                        DisclosureGroup("한 줄로 입력") {
                            TextField("어제 점심 김밥 5천 원 현금", text: $line)
                                .accessibilityIdentifier("sentence")
                            Button(reading ? "읽는 중…" : "입력한 내용으로 채우기") { fill() }
                                .disabled(reading || line.isEmpty).accessibilityIdentifier("fillEntry")
                            if !inputMessage.isEmpty { Text(inputMessage).font(.footnote) }
                        }
                    }
                    if row.kind == .refund { refundLink } else { fields }
                }
                Section {
                    if row.parts != nil {
                        Button("품목별 분류 수정") { splitting = true }
                        if !balanced { Text("품목 합계를 결제 금액에 맞추거나 ‘한 건으로 합치기’를 눌러 주세요.").font(.footnote) }
                    }
                    DisclosureGroup("더 입력하기", isExpanded: $expanded) {
                        if row.parts == nil && row.kind == .expense && !row.linked {
                            Button("영수증으로 상품별로 나누기", systemImage: "receipt") { splitting = true }.disabled(
                                !valid)
                        }
                        DatePicker("거래 날짜와 시간", selection: $row.date, in: ...Date())
                            .onChange(of: row.date) { row.estimated = false }
                        TextField(
                            "결제 수단 이름",
                            text: Binding(
                                get: { row.method },
                                set: {
                                    row.method = $0
                                    typedMethod = true
                                }))
                        TextField("메모 · 이 기기에만 저장", text: $row.memo, axis: .vertical)
                        if row.kind != .refund {
                            Toggle("고정비", isOn: $row.fixed)
                            Text("월세나 구독료처럼 정기적으로 내는 돈이에요.").font(.footnote).foregroundStyle(.secondary)
                            Toggle("합계에서 빼기", isOn: $row.excluded)
                            Text("내역에는 남고 쓴 돈과 들어온 돈을 계산할 때만 빠져요.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    if existing {
                        Text(
                            row.source + " · " + Seoul.text(row.date, "yyyy. M. d. HH:mm")
                                + (row.estimated ? " (시간은 추정했어요)" : ""))
                    }
                }
                if existing && row.kind == .expense && entry.confirmed {
                    let remaining = state.book.available(row.id)
                    Section {
                        Button("환불 기록하기") { refunding = true }
                            .disabled(remaining <= 0 || dirty)
                    } footer: {
                        Text(dirty ? "수정한 내용을 저장한 후 환불을 추가할 수 있어요." : "환불 가능 금액 " + remaining.won)
                    }
                }
                if existing {
                    Section { Button(proposed ? "제안 지우기" : "거래 삭제", role: .destructive) { deleting = true } }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(
                proposed ? "제안 수정" : row.kind == .refund ? "환불 기록" : existing ? "거래 수정" : "거래 추가"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { if dirty { discard = true } else { dismiss() } }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(proposed ? "적용" : "저장") { persist() }
                        .disabled(
                            !valid || !balanced || saving || (row.kind == .refund && row.original == nil)
                                || ((row.review == .merchant
                                    || row.proposal?.warnings.contains("사용처 확인") == true)
                                    && row.kind == .expense
                                    && row.merchant.trimmingCharacters(in: .whitespaces).isEmpty)
                        )
                        .accessibilityIdentifier("save")
                }
            }
            .interactiveDismissDisabled(dirty || saving)
            .confirmationDialog("수정한 내용을 버릴까요?", isPresented: $discard, titleVisibility: .visible) {
                Button("버리기", role: .destructive) { dismiss() }
                Button("계속 작성", role: .cancel) {}
            }
            .confirmationDialog(
                proposed ? "이 제안을 지울까요?" : "이 거래를 삭제할까요?", isPresented: $deleting, titleVisibility: .visible
            ) {
                Button("삭제", role: .destructive) { persist(delete: true) }
            }
            .alert("저장하지 못했어요", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } }))
            {
                Button("확인", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .sheet(isPresented: $splitting) {
                ReceiptEditor(amount: Int64(digits) ?? 0, existing: row.parts) { updated in
                    row.parts = updated
                    if updated != nil {
                        remember = false
                        selectedCategory = false
                    }
                }
            }
            .sheet(isPresented: $findOriginal) {
                OriginalPicker(row: row, amount: Int64(digits)) { row.original = $0.id }
            }
            .sheet(isPresented: $refunding) {
                EntryEditor(
                    entry: Entry(
                        author: row.author, date: Date(), kind: .refund, amount: nil, merchant: row.merchant,
                        category: row.category, original: row.id))
            }
            .onAppear {
                if (row.review == .merchant || row.proposal?.warnings.contains("사용처 확인") == true)
                    && row.amount != nil
                {
                    merchantFocus = true
                }
                if row.kind == .refund && row.original == nil { findOriginal = true }
            }
        }
    }

    private func fill() {
        let snapshot = row
        let original = digits
        let text = line
        let rules = state.book.prefs.rules
        let now = Date()
        guard let simple = KoreanInput.draft(text, now: now, rules: rules) else {
            inputMessage = "한 건씩 금액에 원을 붙여 주세요. 이체나 환불은 직접 입력해 주세요."
            return
        }
        reading = true
        Task {
            defer { reading = false }
            var parsed = simple
            if simple.category == "미분류", let hint = await DeviceAssistant.interpret(text),
                let improved = KoreanInput.draft(text, now: now, rules: rules, hint: hint)
            {
                parsed = improved
            }
            guard line == text, digits == original, row == snapshot, !saving, !Task.isCancelled else {
                return
            }
            digits = String(parsed.value)
            row.date = parsed.date
            row.estimated = true
            row.kind = parsed.kind
            row.original = nil
            row.merchant = parsed.merchant
            if !selectedCategory { row.category = parsed.category }
            if !typedMethod { row.method = parsed.method }
            line = ""
            inputMessage =
                Seoul.text(parsed.date, "M월 d일") + " · " + parsed.kind.rawValue + " · "
                + parsed.value.won + " " + row.method + " · 확인하고 저장해 주세요."
        }
    }
    @ViewBuilder private var fields: some View {
        Picker("거래 종류", selection: $row.kind) {
            ForEach([Kind.expense, .income, .transfer, .settlement], id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        if row.kind == .transfer || row.kind == .settlement {
            Text(row.kind == .transfer ? "내 계좌끼리 옮긴 돈은 합계에 넣지 않아요." : "함께 쓴 돈을 나눠 낸 거래는 합계에 넣지 않아요.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if !existing && !suggestions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(suggestions) { recent in
                        Button(recent.merchant) {
                            row.merchant = recent.merchant
                            if !selectedCategory {
                                row.category = state.book.prefs.rules[recent.key] ?? recent.category
                            }
                            if !typedMethod { row.method = recent.method }
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                    }
                }
            }
        }
        TextField(
            "가게 이름 또는 상대방",
            text: Binding(
                get: { row.merchant },
                set: { name in
                    row.merchant = name
                    if !selectedCategory { row.category = Parser.classify(name, state.book.prefs.rules) }
                })
        ).focused($merchantFocus)
        if row.parts == nil {
            Picker(
                "분류",
                selection: Binding(
                    get: { row.category },
                    set: {
                        row.category = $0
                        selectedCategory = true
                    })
            ) {
                ForEach(categories, id: \.self) { Text($0).tag($0) }
            }
            if let rule = row.correction {
                Toggle("다음에도 이렇게 제안하기", isOn: $remember)
                Text(rule.scope + " · 확정하면 사용처와 분류를 기억하고 다음에도 합계에 같은 방식으로 반영해요.").font(.caption)
            }
            if !proposed && selectedCategory && !row.key.isEmpty { Toggle("다음부터 이 사용처에 적용", isOn: $remember) }
        }
    }
    @ViewBuilder private var refundLink: some View {
        Button {
            findOriginal = true
        } label: {
            if let base = state.book.item(row.original) {
                VStack(alignment: .leading) {
                    Text(base.display + " · " + Seoul.text(base.date, "M월 d일"))
                    Text("더 환불할 수 있는 금액 " + state.book.available(base.id, ignoring: row.id).won).font(.caption)
                }
            } else {
                Text("처음 결제한 내역 찾기")
            }
        }
    }
    private func persist(delete: Bool = false) {
        guard !saving else { return }
        saving = true
        var target = delete ? entry : row
        if delete {
            target.deleted = true
        } else {
            target.review = .ready
            target.duplicateOf = nil
            target.amount = Int64(digits)
        }
        Task {
            do {
                try await state.save(
                    target, remember: !delete && remember,
                    message: delete ? "제안을 지웠어요" : proposed ? "제안을 수정했어요" : "저장했어요")
                state.editor = nil
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}
struct OriginalPicker: View {
    @Environment(Wallet.self) private var state
    @Environment(\.dismiss) private var dismiss
    let row: Entry
    let amount: Int64?
    let onSelect: (Entry) -> Void
    @State private var query = ""
    @State private var suggestedName: String?
    private var matches: [Entry] {
        var used = [UUID: Int64]()
        for entry in state.book.rows where entry.confirmed && entry.kind == .refund && entry.id != row.id {
            if let parent = entry.original { used[parent, default: 0] += entry.value }
        }
        let required = max(1, amount ?? 1)
        return state.book.rows.filter {
            $0.confirmed && $0.kind == .expense && $0.date <= row.date
                && $0.value - (used[$0.id] ?? 0) >= required
                && (query.isEmpty || $0.display.localizedCaseInsensitiveContains(query)
                    || String($0.value).contains(query))
        }.sorted { a, b in
            if let suggestedName, query.isEmpty,
                (a.merchant == suggestedName) != (b.merchant == suggestedName)
            {
                return a.merchant == suggestedName
            }
            let x = (a.key == row.key ? 4 : a.related(to: row) ? 2 : 0) + (a.value == amount ? 1 : 0)
            let y = (b.key == row.key ? 4 : b.related(to: row) ? 2 : 0) + (b.value == amount ? 1 : 0)
            return x == y ? a.date > b.date : x > y
        }
    }
    var body: some View {
        NavigationStack {
            List(matches) { base in
                Button {
                    dismiss()
                    onSelect(base)
                } label: {
                    VStack(alignment: .leading) {
                        Text(base.display + " · " + base.value.won)
                        if row.key != base.key && (base.related(to: row) || suggestedName == base.merchant) {
                            Text("비슷한 이름 · 환불받은 결제가 맞는지 확인해 주세요").font(.caption)
                        }
                        Text(Seoul.text(base.date, "yyyy. M. d. HH:mm")).font(.caption)
                    }
                }
            }.searchable(text: $query, prompt: "사용처 또는 금액")
                .navigationTitle("처음 결제한 내역 선택")
                .task(id: row.id) {
                    let eligible = matches
                    guard !eligible.contains(where: { $0.related(to: row) }) else { return }
                    let options = eligible.map(\.merchant).filter { !$0.isEmpty }
                    suggestedName = await DeviceAssistant.similarName(row.merchant, among: options)
                }
                .overlay {
                    if matches.isEmpty { ContentUnavailableView("환불 가능한 거래가 없어요", systemImage: "receipt") }
                }
                .toolbar { Button("닫기") { dismiss() } }
        }
    }
}
