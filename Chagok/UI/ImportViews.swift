import PhotosUI
import SwiftUI

struct StatementComparison: View {
    let review: StatementReview
    let add: ([Candidate]) -> Void
    @State private var include = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body: some View {
        let selected = review.pending + (include ? review.matched : [])
        NavigationStack {
            List {
                Section {
                    Text(
                        "읽은 내역 \(review.pending.count+review.matched.count)건 · 이미 기록함 \(review.matched.count)건"
                    ).bold()
                    if review.skipped > 0 { Text("읽지 못한 행 또는 페이지 \(review.skipped)개가 있어요. 원본과 비교해 주세요.") }
                    Text("읽어 낸 건만 비교했어요. 빠진 내역이 있는지 확인해 주세요.").font(.footnote)
                }
                if !review.pending.isEmpty {
                    Section("확인할 거래 \(review.pending.count)건") {
                        ForEach(review.pending) { item in candidate(item) }
                    }
                }
                if !review.matched.isEmpty {
                    DisclosureGroup("이미 기록한 거래 \(review.matched.count)건") {
                        Toggle("이미 기록한 거래도 제안에 넣기", isOn: $include)
                        ForEach(review.matched) { item in candidate(item) }
                    }
                }
            }.navigationTitle("기존 내역과 비교").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    if !selected.isEmpty {
                        Button("\(selected.count)건을 거래 제안에 넣기") { add(selected) }.buttonStyle(.borderedProminent)
                            .controlSize(.large).padding(8)
                    }
                }
        }.overlay { if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() } }
    }
    private func candidate(_ item: Candidate) -> some View {
        let row = item.row
        return VStack(alignment: .leading) {
            LabeledContent(row.display, value: row.amount?.won ?? "금액 확인")
            Text(Seoul.text(row.date, row.estimated ? "yy.M.d" : "yy.M.d HH:mm") + " · " + row.kind.rawValue)
                .font(.caption)
            if let warning = item.warnings.first {
                Label(warning, systemImage: "info.circle").font(.footnote)
            }
        }.monospacedDigit()
    }
}

struct ReceiptEditor: View {
    let amount: Int64
    let existing: [PurchasePart]?
    let apply: ([PurchasePart]?) -> Void
    @State private var rows = [PurchasePart]()
    @State private var suggestions = [UUID: TextChoice]()
    @State private var extracted = [PurchasePart]()
    @State private var photo: PhotosPickerItem?
    @State private var problem: String?
    @State private var busy = false
    @State private var started = false
    @State private var discard = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let total = rows.reduce(Int64(0)) { $0 + $1.amount }
        let valid = PurchasePart.valid(rows, total: amount)
        NavigationStack {
            List {
                Section {
                    if rows.isEmpty {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("영수증 사진 선택", systemImage: "receipt")
                        }
                        if busy { ProgressView("품목 읽는 중") }
                        if let problem { Text(problem).font(.footnote) }
                    }
                    ForEach($rows) { $item in
                        VStack(alignment: .leading) {
                            TextField("품목 이름", text: $item.name)
                            if item.category == "미분류", let suggestion = suggestions[item.id],
                                suggestion.merchant == item.name
                            {
                                Button("AI 추천 · " + suggestion.category) {
                                    item.category = suggestion.category
                                }
                                .buttonStyle(.borderless).frame(minHeight: 44)
                            }
                            HStack {
                                Picker("분류", selection: $item.category) {
                                    ForEach(categories, id: \.self) { Text($0).tag($0) }
                                }.labelsHidden().accessibilityLabel("품목 분류")
                                TextField(
                                    "금액",
                                    text: Binding(
                                        get: { item.amount == 0 ? "" : item.amount.comma },
                                        set: { value in
                                            let digits = value.filter(\.isNumber)
                                            if digits.isEmpty {
                                                item.amount = 0
                                            } else if let n = Int64(digits), n <= .limit {
                                                item.amount = n
                                            }
                                        })
                                ).keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit()
                                    .accessibilityLabel("품목 금액")
                                Text("원")
                            }
                        }
                    }.onDelete { rows.remove(atOffsets: $0) }
                    Button("품목 추가", systemImage: "plus") {
                        rows.append(
                            PurchasePart(
                                name: "", category: "미분류", amount: min(.limit, max(0, amount - total))))
                    }.disabled(rows.count >= 100)
                } footer: {
                    Text("할인 후 금액으로 맞춰 주세요. 일부만 환불하면 마지막 품목부터 금액을 빼요. 사진은 저장하지 않아요.")
                }
                if existing != nil {
                    Button("한 건으로 합치기", role: .destructive) {
                        apply(nil)
                        dismiss()
                    }
                }
            }.disabled(busy).navigationTitle("품목 나누기").navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    VStack {
                        Text("품목 \(total.won) / 결제 \(amount.won)").bold().monospacedDigit()
                        if amount != total {
                            Text(abs(amount - total).won + (total > amount ? " 초과" : " 남음"))
                        } else if !valid {
                            Text("품목 이름과 금액을 확인해 주세요. 긴 번호는 사용할 수 없어요.")
                        }
                    }.font(.subheadline).padding(10).frame(maxWidth: .infinity).background(.regularMaterial)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소") { if rows != (existing ?? []) { discard = true } else { dismiss() } }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("적용") {
                            apply(rows)
                            dismiss()
                        }.disabled(!valid || busy)
                    }
                }
        }.interactiveDismissDisabled(rows != (existing ?? []))
            .confirmationDialog("상품별로 수정한 내용을 버릴까요?", isPresented: $discard, titleVisibility: .visible) {
                Button("수정한 내용 버리기", role: .destructive) { dismiss() }
            }
            .onAppear {
                if !started {
                    rows = existing ?? []
                    started = true
                }
            }
            .task(id: extracted) {
                guard DeviceAssistant.available else { return }
                for item in extracted.filter({ $0.category == "미분류" }).prefix(5) {
                    guard !Task.isCancelled else { return }
                    guard rows.contains(item), let choice = await DeviceAssistant.interpret(item.name),
                        choice.category != "미분류", !Task.isCancelled, rows.contains(item)
                    else { continue }
                    suggestions[item.id] = TextChoice(merchant: item.name, category: choice.category)
                }
            }
            .task(id: photo) {
                guard let photo else { return }
                busy = true
                defer {
                    busy = false
                    self.photo = nil
                }
                do {
                    guard let bytes = try await photo.loadTransferable(type: Data.self) else {
                        throw CaptureError.unreadable
                    }
                    let lines = try await VisionReader.recognize(bytes)
                    let items = PurchasePart.read(lines)
                    guard !items.isEmpty else { throw CaptureError.unreadable }
                    if !Task.isCancelled {
                        rows = items
                        extracted = items
                    }
                } catch { problem = "영수증에서 상품을 찾지 못했어요. 다시 찍거나 직접 추가해 주세요." }
            }
    }
}
