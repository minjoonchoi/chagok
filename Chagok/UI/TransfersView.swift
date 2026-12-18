import SwiftUI

extension Wallet {
    func transferAction(_ message: String, _ work: @escaping @Sendable (inout Ledger) throws -> Reversal) {
        Task {
            do {
                let change = try await Store.shared.update(work)
                await refresh()
                toast = Feedback(message: message, undo: change)
                await Sync.shared.run()
            } catch { problem = error.localizedDescription }
        }
    }
    func accountLabel(_ row: Entry) -> String {
        guard let id = row.move?.account else { return row.source }
        return book.prefs.directory.accounts[id]?.label ?? id
    }
}
struct TransferComparison: View {
    @Environment(Wallet.self) private var state
    let first: Entry
    let second: Entry
    @State private var remember = false
    var body: some View {
        let outgoing = first.move?.incoming == true ? second : first
        let incoming = first.move?.incoming == true ? first : second
        VStack(alignment: .leading, spacing: 12) {
            if !first.linked { Text("내 계좌 간 이체인가요?").font(.headline) }
            detail(outgoing, "출금")
            Divider()
            detail(incoming, "입금")
            if first.linked {
                Text(first.move?.automatic == true ? "저장한 규칙으로 묶었어요." : "직접 확인한 이체예요.")
                Text("수입과 지출에서 제외했어요. 해제하면 두 원본이 거래 제안으로 돌아가고 해당 자동 규칙은 꺼져요.").font(.footnote)
                Button("이체 연결 해제", role: .destructive) {
                    let row = first
                    state.transferAction("두 거래를 분리했어요") { try $0.unlink(row) }
                }
            } else {
                if TransferRule(first, second) != nil && first.canLearn && second.canLearn {
                    Toggle("다음부터 같은 계좌와 상대방이면 묶어서 제안", isOn: $remember)
                    Text("이체로 확인하면 두 계좌가 내 계좌로 등록돼요. 시각이 불확실하거나 후보가 여럿이면 다시 물어봐요.").font(.footnote)
                } else {
                    Text("계좌나 상대방을 구별할 정보가 부족해 이번 거래만 확인해요. 식별한 계좌만 내 계좌로 등록돼요.").font(.footnote)
                }
                Button("내 계좌 이체") {
                    let a = first
                    let b = second
                    let save = remember
                    state.transferAction("이체로 묶었어요 · 확정 전") { try $0.resolve(a, b, remember: save) }
                }.buttonStyle(.borderedProminent)
                Button("별도 거래") {
                    let a = first
                    let b = second
                    state.transferAction("각 거래의 용도를 확인해 주세요") { try $0.resolve(a, b, separate: true) }
                }
            }
        }.buttonStyle(.bordered).controlSize(.large).padding(.vertical, 4)
    }
    private func detail(_ row: Entry, _ side: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(side + " · " + state.accountLabel(row)).font(.subheadline)
            Text(row.value.won).monospacedDigit().bold()
            Text(row.display + " · " + row.source).font(.callout)
            Text(
                Seoul.text(row.date, row.dayOnly ? "yyyy.M.d 시각 미표기" : "yyyy.M.d HH:mm")
                    + (row.estimated ? " (추정)" : "")
            ).font(.caption)
        }
    }
}

struct AccountsView: View {
    @Environment(Wallet.self) private var state
    @State private var bank = BankAccount.banks[0]
    @State private var suffix = ""
    var body: some View {
        let directory = state.book.prefs.directory
        Form {
            Section {
                ForEach(directory.accounts.values.sorted { $0.id < $1.id }) { account in
                    NavigationLink {
                        AccountEdit(account: account)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(account.label)
                            Text(account.owned ? "내 계좌" : "소유 미확인").font(.caption)
                        }
                    }
                }
            } header: {
                Text("발견한 계좌")
            } footer: {
                Text("미리 등록하지 않아도 돼요. 은행과 끝 네 자리를 구별할 수 있을 때만 여기에 표시해요. 계좌 정보는 기기에만 보관해요.")
            }
            Section("자동 이체 분류") {
                if directory.rules.isEmpty { Text("거래 제안에서 자동 묶기를 켤 수 있어요.").foregroundStyle(.secondary) }
                ForEach(
                    directory.rules.sorted {
                        ($0.accounts + $0.peers).lexicographicallyPrecedes($1.accounts + $1.peers)
                    }, id: \.self
                ) { rule in
                    VStack(alignment: .leading) {
                        Text(rule.accounts.joined(separator: " ↔ "))
                        Text(rule.peers.map { $0.isEmpty ? "상대방 미표기" : $0 }.joined(separator: " · ")).font(
                            .footnote)
                        Button("자동 처리 끄기", role: .destructive) {
                            Task {
                                do { try await state.configure { $0.directory.rules.remove(rule) } } catch {
                                    state.problem = error.localizedDescription
                                }
                            }
                        }.buttonStyle(.borderless).frame(minHeight: 44)
                    }
                }
            }
            Section("직접 등록 · 선택 사항") {
                Picker("은행", selection: $bank) { ForEach(BankAccount.banks, id: \.self) { Text($0) } }
                TextField("계좌 끝 네 자리", text: $suffix).keyboardType(.numberPad)
                    .onChange(of: suffix) {
                        suffix = String(suffix.filter { $0.isASCII && $0.isNumber }.prefix(4))
                    }
                Button("내 계좌 추가") {
                    let id = bank + " •" + suffix
                    Task {
                        do {
                            try await state.configure { prefs in
                                var item = prefs.directory.accounts[id] ?? BankAccount(id: id)
                                item.owned = true
                                prefs.directory.save(item)
                            }
                            suffix = ""
                        } catch { state.problem = error.localizedDescription }
                    }
                }.disabled(suffix.count != 4)
            }
        }.navigationTitle("내 계좌와 이체")
    }
}
private struct AccountEdit: View {
    @Environment(Wallet.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State var account: BankAccount
    var body: some View {
        Form {
            TextField("별칭", text: $account.alias)
            Toggle("내 계좌", isOn: $account.owned)
            Text("내 계좌를 끄면 관련 자동 처리 규칙이 삭제돼요. 이미 묶인 이체는 내역에서 해제할 수 있어요.").font(.footnote)
            Button("저장") {
                let value = BankAccount(
                    id: account.id, alias: Parser.safe(String(account.alias.prefix(32))), owned: account.owned
                )
                Task {
                    do {
                        try await state.configure { $0.directory.save(value) }
                        dismiss()
                    } catch { state.problem = error.localizedDescription }
                }
            }
        }.navigationTitle(account.id)
    }
}
