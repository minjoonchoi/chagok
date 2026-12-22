import SwiftUI

struct SettingsView: View {
    @AppStorage(LedgerFriend.storageKey) private var friend = LedgerFriend.rabbit
    @Environment(\.chagokTheme) private var theme
    @Environment(Wallet.self) private var state
    var body: some View {
        List {
            NavigationLink {
                ThemePicker()
            } label: {
                HStack {
                    Label("캐릭터와 테마", systemImage: "paintpalette")
                    Spacer()
                    Text(friend.title + " · " + theme.title).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("themePicker")
            NavigationLink {
                SetupView()
            } label: {
                Label("알림으로 거래 제안 받기", systemImage: "bolt")
            }
            NavigationLink {
                AccountsView()
            } label: {
                Label("내 계좌와 이체", systemImage: "arrow.left.arrow.right")
            }
            NavigationLink {
                GoogleView()
            } label: {
                Label("Google 시트 가져오기 · 내보내기", systemImage: "arrow.up.arrow.down")
            }
            NavigationLink {
                BudgetView()
            } label: {
                Label("한 달 예산", systemImage: "calendar")
            }
            NavigationLink {
                RulesView()
            } label: {
                Label("사용처별 분류 설정", systemImage: "tag")
            }
        }.navigationTitle("설정")
    }
}

struct GoogleView: View {
    @Environment(Wallet.self) private var state
    @State private var importing = false
    @State private var input = ""
    @State private var session: SheetTransfer?
    @State private var preview: SheetImport?
    @State private var resultURL: URL?
    @State private var receipt: String?
    @State private var problem: String?
    @State private var busy = false
    private var validLink: Bool { (try? SheetArchive.documentID(input)) != nil }

    var body: some View {
        let archive = SheetArchive(state.book)
        Form {
            Section {
                Label("내 기록은 어디에 저장되나요?", systemImage: "iphone")
                Text("기록과 분석은 이 iPhone에서 처리해요. 직접 가져오거나 내보낼 때만 Google 시트에 연결해요.").font(.subheadline)
            }
            Picker("무엇을 할까요?", selection: $importing) {
                Text("내보내기").tag(false)
                Text("가져오기").tag(true)
            }.pickerStyle(.segmented).onChange(of: importing) { reset() }
            if let receipt {
                Section("완료") {
                    Text(receipt)
                    if let resultURL { Link("새 시트 열기", destination: resultURL) }
                    Button("다시 시작") { reset() }
                }
            } else {
                if importing {
                    Section {
                        TextField("Google 시트 링크 또는 문서 ID", text: $input)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(preview != nil)
                        if !input.isEmpty && !validLink {
                            Text(TransferError.invalidLink.localizedDescription).font(.footnote)
                        }
                    } header: {
                        Text("차곡에서 내보낸 시트")
                    } footer: {
                        Text("내보낼 때 사용한 계정으로 ‘거래’ 탭을 읽어요. 이미 가져온 거래는 건너뛰어요. 기존 내역은 바꾸지 않고 삭제한 거래는 되살리지 않아요.")
                    }
                } else {
                    Section("새 Google 시트에 저장") {
                        summary(archive.rows)
                        Text("거래 날짜와 시간, 종류, 금액, 사용처, 분류, 카드나 계좌 이름을 내보내요. 고정비 표시, 합계 포함 여부, 거래와 작성자를 구분하는 ID, 처음 결제한 거래의 ID와 수정 버전도 포함해요.").font(
                            .footnote)
                        Text(
                            "영수증은 결제 한 건으로 내보내요. 품목별 분류, 아직 확정하지 않은 제안, 메모, 계좌 등록 정보, 설정은 이 기기에만 남아요. 내보낸 문서는 이후 장부를 수정해도 바뀌지 않아요."
                        ).font(
                            .footnote)
                        if archive.rows.count > SheetArchive.limit {
                            Text(TransferError.limit.localizedDescription)
                        }
                    }
                }
                if let preview {
                    Section("가져올 내역") {
                        summary(preview.additions)
                        LabeledContent("바로 기록", value: "\(preview.confirmedCount)건")
                        LabeledContent("확인할 거래", value: "\(preview.reviewCount)건")
                        LabeledContent("이미 있거나 삭제된 거래", value: "\(preview.skipped)건")
                        if !preview.additions.isEmpty {
                            NavigationLink("거래별로 살펴보기") {
                                List(preview.additions) { row in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(row.display).font(.headline)
                                        Text(
                                            Seoul.text(row.date, "yyyy.M.d HH:mm") + " · " + row.kind.rawValue
                                                + " " + row.value.won
                                        ).monospacedDigit()
                                        Text(row.confirmed ? row.category : "거래 제안에 추가").font(.caption)
                                    }
                                }.navigationTitle("가져올 거래")
                            }
                        }
                    }
                }
                Section {
                    if let session {
                        LabeledContent("Google 계정", value: session.account)
                        if let preview {
                            if !preview.additions.isEmpty {
                                Button("이 기기에 \(preview.additions.count)건 추가") {
                                    work {
                                        try await Store.shared.update { try preview.apply(to: &$0) }
                                        await state.refresh()
                                        finish(
                                            "장부에 \(preview.confirmedCount)건, 거래 제안에 \(preview.reviewCount)건을 추가했어요."
                                        )
                                    }
                                }.accessibilityIdentifier("applyImport")
                            } else {
                                Text("새로 추가할 거래가 없어요.")
                            }
                        } else if importing {
                            Button("가져올 거래 미리보기") {
                                work {
                                    let data = try await session.read(input)
                                    let book = try await Store.shared.read()
                                    preview = try await Task.detached(priority: .userInitiated) {
                                        try SheetImport(data, into: book)
                                    }.value
                                }
                            }.disabled(!validLink)
                        } else {
                            Button("확정한 거래 \(archive.rows.count)건 내보내기") {
                                work {
                                    let link = try await session.export(archive)
                                    finish("새 시트에 \(archive.rows.count)건을 저장했어요.", url: link)
                                }
                            }.disabled(archive.rows.isEmpty || archive.rows.count > SheetArchive.limit)
                        }
                        Button("취소", role: .cancel) { reset() }
                    } else {
                        Button("Google 계정 선택") { work { session = try await SheetTransfer.authorize() } }
                            .disabled(
                                importing
                                    ? !validLink
                                    : archive.rows.isEmpty || archive.rows.count > SheetArchive.limit
                            )
                            .accessibilityIdentifier("transferSignIn")
                    }
                    if busy { ProgressView("처리 중") }
                }
            }
        }.disabled(busy).navigationBarBackButtonHidden(busy)
            .navigationTitle("Google 시트 가져오기 · 내보내기").navigationBarTitleDisplayMode(.inline)
            .alert(
                "작업을 마치지 못했어요",
                isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
            ) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
    }
    @ViewBuilder private func summary(_ rows: [Entry]) -> some View {
        LabeledContent("거래", value: "\(rows.count)건")
        if let first = rows.map(\.date).min(), let last = rows.map(\.date).max() {
            Text(Seoul.text(first, "yyyy.MM.dd") + " – " + Seoul.text(last, "yyyy.MM.dd")).font(.subheadline)
        }
    }
    private func reset() {
        session = nil
        preview = nil
        resultURL = nil
        receipt = nil
        problem = nil
    }
    private func finish(_ message: String, url: URL? = nil) {
        reset()
        receipt = message
        resultURL = url
        input = ""
    }
    private func work(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await operation() } catch is CancellationError { reset() } catch let failure
                as TransferError
            {
                if failure == .changed { preview = nil }
                if failure == .auth || failure == .access { session = nil }
                problem = failure.localizedDescription
            } catch { problem = "저장하지 못했어요. 내역을 확인하고 다시 시도해 주세요." }
        }
    }
}

private struct BudgetView: View {
    @Environment(Wallet.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var digits = ""
    var body: some View {
        Form {
            Section(Seoul.text(state.month, "yyyy년 M월")) {
                HStack {
                    WonField(digits: $digits)
                    Text("원")
                }
                Button("저장") { apply(Int64(digits)) }.disabled(
                    !(1...Int64.limit).contains(Int64(digits) ?? 0))
                if state.book.prefs.budgets[state.key] != nil {
                    Button("예산 지우기", role: .destructive) { apply(nil) }
                }
            }
        }.navigationTitle("한 달 예산").onAppear {
            digits = state.book.prefs.budgets[state.key].map { String($0) } ?? ""
        }
    }
    func apply(_ amount: Int64?) {
        let key = state.key
        Task {
            do {
                try await state.configure { $0.budgets[key] = amount }
                dismiss()
            } catch { state.problem = error.localizedDescription }
        }
    }
}
private struct RulesView: View {
    @Environment(Wallet.self) private var state
    var body: some View {
        List {
            let saved = state.book.prefs.corrections ?? [:]
            ForEach(saved.keys.sorted(), id: \.self) { key in
                if let rule = saved[key] {
                    Menu {
                        ForEach(categories, id: \.self) { category in
                            Button(category) {
                                var copy = rule
                                copy.category = category
                                change(key, copy)
                            }
                        }
                        Button(rule.excluded ? "합계에 넣기" : "합계에서 빼기") {
                            var copy = rule
                            copy.excluded.toggle()
                            change(key, copy)
                        }
                        Button("자동 분류 끄기", role: .destructive) { change(key, nil) }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(rule.scope)
                            Text(rule.merchant + " · " + rule.category + (rule.excluded ? " · 합계에서 뺌" : ""))
                                .font(.caption)
                        }
                    }
                }
            }
            if state.book.prefs.rules.isEmpty && saved.isEmpty {
                ContentUnavailableView(
                    "저장된 규칙이 없어요", systemImage: "tag",
                    description: Text("거래를 열고 분류를 바꾼 뒤 ‘다음부터 이 사용처에 적용’을 켜세요."))
            }
            ForEach(state.book.prefs.rules.keys.sorted(), id: \.self) { key in
                Menu {
                    ForEach(categories, id: \.self) { category in Button(category) { update(key, category) } }
                    Button("자동 분류 끄기", role: .destructive) { update(key, nil) }
                } label: {
                    LabeledContent(key, value: state.book.prefs.rules[key] ?? "")
                }
            }
        }.navigationTitle("사용처별 분류 설정")
    }
    private func change(_ key: String, _ value: Correction?) {
        Task {
            do { try await state.configure { $0.corrections?[key] = value } } catch {
                state.problem = error.localizedDescription
            }
        }
    }
    private func update(_ key: String, _ value: String?) {
        Task {
            do { try await state.configure { $0.rules[key] = value } } catch {
                state.problem = error.localizedDescription
            }
        }
    }
}
