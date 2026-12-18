import SwiftUI

struct SettingsView: View {
    @Environment(\.chagokTheme) private var theme
    @Environment(Wallet.self) private var state
    var body: some View {
        List {
            NavigationLink {
                ThemePicker()
            } label: {
                HStack {
                    Label("테마", systemImage: "paintpalette")
                    Spacer()
                    Text(theme.title).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("themePicker")
            NavigationLink {
                SetupView()
            } label: {
                Label("자동 기록", systemImage: "bolt")
            }
            NavigationLink {
                AccountsView()
            } label: {
                Label("내 계좌와 이체", systemImage: "arrow.left.arrow.right")
            }
            NavigationLink {
                GoogleView()
            } label: {
                Label("Google 시트", systemImage: "tablecells")
            }
            NavigationLink {
                BudgetView()
            } label: {
                Label("월 예산", systemImage: "calendar")
            }
            NavigationLink {
                RulesView()
            } label: {
                Label("분류 규칙", systemImage: "tag")
            }
        }.navigationTitle("설정")
    }
}

struct GoogleView: View {
    @Environment(Wallet.self) private var state
    @State private var account: String?
    @State private var saving = false
    @State private var info: String?
    private var dates: String {
        let rows = state.book.rows.filter { $0.confirmed && !$0.shadow }.map(\.date)
        guard let first = rows.min(), let last = rows.max() else { return "현재 전송할 내역이 없어요." }
        return Seoul.text(first, "yyyy.MM.dd") + " – " + Seoul.text(last, "yyyy.MM.dd") + " · \(rows.count)건"
    }
    var body: some View {
        Form {
            if let dest = state.book.prefs.destination {
                Section("전송 상태") {
                    if let success = state.book.prefs.lastSync {
                        LabeledContent("마지막 전송", value: Seoul.stamp(success))
                    }
                    Text("전송 대기 \(state.book.rows.filter(\.pending).count)건")
                    if let issue = state.book.prefs.failure {
                        Text(issue.rawValue).foregroundStyle(.secondary)
                    }
                    Button("지금 동기화") { work { await Sync.shared.run(force: true) } }
                    if let link = URL(
                        string: "https://docs.google.com/spreadsheets/d/" + dest.document
                            + "/edit#gid=\(dest.tab)")
                    {
                        Link("거래 시트 열기", destination: link)
                    }
                }
            }
            Section(state.book.prefs.destination == nil ? "내 장부를 시트에도 저장하기" : "기존 계정 다시 연결") {
                Text(dates)
                Text("거래 일시, 유형, 금액, 사용처, 분류, 결제수단 별칭, 고정비·제외 여부와 동기화용 ID를 보내요. 메모와 확인 중인 거래는 기기에만 남아요.")
                    .font(.subheadline)
                if let account {
                    LabeledContent("계정", value: account)
                    Button(state.book.prefs.destination == nil ? "동의하고 전용 시트 만들기" : "이 계정으로 계속") {
                        work {
                            try await Sync.shared.connect()
                            self.account = nil
                        }
                    }
                    Button("취소", role: .cancel) { self.account = nil }
                } else {
                    Button("Google 계정 선택") { work { account = try await Sync.shared.signIn() } }
                }
                if saving { ProgressView() }
                if let info { Text(info).foregroundStyle(.secondary) }
            } footer: {
                Text(
                    "거래는 앱에서 수정하세요. 시트는 열람용으로 사용하고 별도 탭에서 분석하세요. 앱을 오래 열지 않으면 전송이 늦어질 수 있어요. 시트에서 앱으로 복원하거나 수정 사항을 가져오지 않아요."
                )
            }
        }.disabled(saving).navigationTitle("Google 시트")
    }
    private func work(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !saving else { return }
        saving = true
        info = nil
        Task {
            defer { saving = false }
            do {
                try await operation()
                await state.refresh()
            } catch let e as SyncFailure { info = e.rawValue } catch let e as LedgerError {
                info = e.rawValue
            } catch { info = "연결하지 못했어요. 계정 권한과 네트워크를 확인해 주세요." }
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
                    Button("예산 해제", role: .destructive) { apply(nil) }
                }
            }
        }.navigationTitle("월 예산").onAppear {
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
            if state.book.prefs.rules.isEmpty {
                ContentUnavailableView(
                    "저장된 규칙이 없어요", systemImage: "tag",
                    description: Text("거래를 열고 분류를 바꾼 뒤 ‘다음부터 이 사용처에 적용’을 켜세요."))
            }
            ForEach(state.book.prefs.rules.keys.sorted(), id: \.self) { key in
                Menu {
                    ForEach(categories, id: \.self) { category in Button(category) { update(key, category) } }
                    Button("규칙 해제", role: .destructive) { update(key, nil) }
                } label: {
                    LabeledContent(key, value: state.book.prefs.rules[key] ?? "")
                }
            }
        }.navigationTitle("분류 규칙")
    }
    private func update(_ key: String, _ value: String?) {
        Task {
            do { try await state.configure { $0.rules[key] = value } } catch {
                state.problem = error.localizedDescription
            }
        }
    }
}
