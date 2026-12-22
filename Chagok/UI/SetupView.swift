import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SetupView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Wallet.self) private var state
    @Environment(\.openURL) private var openURL
    @AppStorage("haru.setup.source") private var selection = ShortcutSource.toss.rawValue
    @AppStorage("haru.setup.attempts") private var stored = Data()
    @AppStorage("haru.setup.manual") private var manual = false
    @State private var demo: Entry?
    @State private var testingAI = false
    @State private var aiResult: String?
    @State private var warning: String?
    @State private var adjusting = false
    @State private var showManual = false
    @State private var alternate = false
    private var source: ShortcutSource { ShortcutSource(rawValue: selection) ?? .toss }
    private var attempts: [String: SetupAttempt] {
        (try? JSONDecoder().decode([String: SetupAttempt].self, from: stored)) ?? [:]
    }
    private var progress: SetupProgress {
        SetupProgress(source: source, attempt: attempts[selection], prefs: state.book.prefs)
    }
    private var link: URL? {
        source.importPage(
            (Bundle.main.object(forInfoDictionaryKey: "ChagokShortcutLinks")
                ?? Bundle.main.object(forInfoDictionaryKey: "HaruShortcutLinks")) as? [String: String] ?? [:])
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    if !progress.hasAttempt && !typeSize.isAccessibilitySize {
                        SceneFriend(scene: .shortcut).frame(width: 56, height: 52)
                    }
                    Picker("알림을 받을 앱이나 문자", selection: $selection) {
                        ForEach(ShortcutSource.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }.accessibilityIdentifier("financeSource")
                }
            } footer: {
                Text(
                    "알림을 받으면 거래를 제안해요. 확정해야 내역에 남아요. 토스와 카드사 중 한 곳부터 연결하세요. 여러 앱을 연결할 때는 출처에 각 앱 이름을 넣어 주세요. 겹치는 기록은 ‘거래 제안’에서 비교할 수 있어요."
                )
            }
            if progress.hasAttempt && !adjusting {
                followUp
            } else {
                if let link, !alternate && !adjusting {
                    Section {
                        Button("준비된 단축어 추가", systemImage: "square.and.arrow.down") {
                            start(.template, url: link)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                        Text("가져온 단축어의 앱을 \(selection)로 선택하고 자동화를 켜세요. 본문과 제목은 미리 연결해 두었어요.").font(.footnote)
                        Button("다른 방법으로 연결") { alternate = true }
                    }
                } else {
                    if source.isNamed {
                        Picker("연결 방법", selection: $manual) {
                            Text("설명 붙여넣기").tag(false)
                            Text("직접 연결").tag(true)
                        }.pickerStyle(.segmented)
                    }
                    if !manual, let text = source.instruction {
                        Section {
                            Text("새 단축어의 설명에 붙여넣고 ‘\(selection)’ 알림과 ‘금융 알림 기록’ 동작 하나만 있는지 확인하세요.")
                            Button("설명 복사하고 단축어 열기", systemImage: "arrow.up.forward.app") {
                                start(.description, url: ShortcutSource.create, copy: text)
                            }.accessibilityIdentifier("copySetup").buttonStyle(.borderedProminent)
                                .controlSize(.large)
                            DisclosureGroup("복사할 설명 보기") {
                                Text(text).font(.subheadline).textSelection(.enabled)
                            }
                        } footer: {
                            Text(
                                "Apple Intelligence의 설명 생성 기능이 필요해요. 설명 칸이 없으면 ‘직접 연결’을 선택하세요. 복사한 설명은 이 기기에서 10분 후 만료돼요."
                            )
                        }
                    } else {
                        Section {
                            Button("동작 이름 복사하고 단축어 열기", systemImage: "square.on.square") {
                                start(.manual, url: ShortcutSource.create, copy: ShortcutSource.action)
                            }.accessibilityIdentifier("manualSetup").buttonStyle(.borderedProminent)
                                .controlSize(.large)
                            steps
                        }
                    }
                }
                if adjusting {
                    Button("기존 설정으로 돌아가기") { adjusting = false }
                }
            }
            if let warning { Section { Text(warning).foregroundStyle(.secondary) } }
            if let receipt = progress.match {
                ShortcutActivityView(receipt: receipt, source: selection, now: state.clock)
            } else if let receipt = progress.unidentified {
                ShortcutActivityView(receipt: receipt, source: "보낸 앱을 모르는 알림", now: state.clock)
            }
            Section {
                DisclosureGroup("화면이 잠겼을 때도 되는지 확인") {
                    automationChecks
                }.accessibilityIdentifier("automationChecks")
                NavigationLink {
                    CaptureView()
                } label: {
                    Label("빠진 거래를 사진에서 가져오기", systemImage: "photo.on.rectangle")
                }.accessibilityIdentifier("recoverByCapture")
                Button("예시 결제로 확인하기") {
                    demo = Parser.parse(
                        Notice(title: "봄식당", body: "카드 승인 12,500원 누적 842,000원"), prefs: state.book.prefs,
                        now: Date())
                }.accessibilityIdentifier("demoSetup")
                if let demo { Text("예시 · " + demo.display + " · " + demo.value.won + " · " + demo.category) }
            } footer: {
                Text("차곡을 열어 둘 필요는 없어요. 놓친 알림은 나중에 불러올 수 없어요. 예시는 저장하지 않아요.")
            }
            Section {
                LabeledContent("알림과 캡처", value: DeviceAssistant.available ? "기본 규칙 + AI" : "기본 규칙")
                if DeviceAssistant.available {
                    Button(testingAI ? "분석 중…" : "가상 알림으로 AI 확인하기") {
                        testingAI = true
                        aiResult = nil
                        Task {
                            defer { testingAI = false }
                            var demoBook = Ledger()
                            let notice = Notice(body: "달빛베이커리에서 6,500원이 차감됐어요.")
                            guard let draft = try? demoBook.stageDelivery(
                                ShortcutDelivery(notice, prefs: demoBook.prefs, now: Date())),
                                let input = draft.input, let hint = await DeviceAssistant.extract(input),
                                (try? demoBook.applyHint(hint, to: input)) == true, let row = demoBook.rows.first
                            else {
                                aiResult = "이번에는 AI 제안이 없어요. 기본 규칙으로 계속 기록할 수 있어요."
                                return
                            }
                            aiResult = "예시 · " + row.display + " · " + row.value.won + " · " + row.category
                        }
                    }.disabled(testingAI)
                    if let aiResult { Text(aiResult).font(.footnote) }
                }
            } header: {
                Text("이 기기에서 분석")
            } footer: {
                Text("제안에서 실제 알림과 비교할 수 있어요. 민감한 번호와 잔액은 가리고, 확정하거나 제안을 지우면 문구를 지워요. AI를 쓸 수 없을 때도 기본 규칙으로 제안을 만들어요.")
            }
        }
        .navigationTitle("알림으로 거래 제안 받기").navigationBarTitleDisplayMode(.inline)
        .onChange(of: selection) {
            adjusting = false
            warning = nil
            showManual = false
            alternate = false
            demo = nil
        }
    }

    @ViewBuilder private var steps: some View {
        Text(
            source == .sms
                ? "1. ‘메시지를 받을 때’에서 금융사 발신자만 지정하세요."
                : "1. ‘알림을 받을 때’에서 \(source.isNamed ? selection : "금융 앱 한 곳")만 선택하세요. 문구 필터는 비워 두세요.")
        Text("2. 동작 검색에 복사한 ‘금융 알림 기록’을 붙여넣고 추가하세요.")
        Text("3. 본문 칸에서 ‘단축어 입력’을 지우고 변수 선택 → \(source.mapping)을 고르세요.")
        DisclosureGroup("각 칸에 넣을 내용") {
            ForEach(source.fields, id: \.name) { field in
                LabeledContent(field.name, value: field.value)
            }
            Text(
                source == .sms
                    ? "출처는 ‘거래 문자’라고 입력하세요. 다른 칸은 비워 두세요."
                    : "출처에는 앱 이름을 직접 쓰세요. 부제와 날짜가 없으면 비워 두세요. ‘매번 묻기’는 사용하지 마세요."
            )
            .font(.footnote)
        }.accessibilityIdentifier("shortcutMapping")
    }

    @ViewBuilder private var automationChecks: some View {
        Text("자동화가 시작되는 조건을 열어 자동화를 켜고 ‘실행 전 확인’이 보이면 끄세요. 실행 알림은 선택 사항이에요.")
        Text("잠금 중에도 실행하려면 단축어 편집 → ⓘ → 개인정보 보호에서 ‘잠겨 있을 때 실행 허용’을 확인하세요.")
        Text("첫 알림은 잠금 해제 상태에서 확인하고 다음은 화면을 잠근 채 받아 보세요. 권한 요청이 나오면 대상 앱과 동작을 확인하세요.")
        Text("잠금 중에는 내용이 전달되지 않을 수 있어요. 미리보기 보안은 그대로 두세요. 강제 종료했다면 차곡을 다시 열고, 재시동했다면 먼저 잠금을 풀어 주세요.")
    }

    @ViewBuilder private var followUp: some View {
        Section {
            Label(
                progress.title,
                systemImage: progress.latest == nil
                    ? "clock" : (progress.latest?.outcome == .recorded ? "checkmark.circle" : "info.circle")
            )
            .font(.headline).accessibilityIdentifier("setupStatus")
            if let receipt = progress.latest {
                Text(
                    Seoul.stamp(receipt.time)
                        + (progress.unidentified == nil ? " · 출처 " + selection : " · 출처 미지정")
                )
                .font(.subheadline).foregroundStyle(.secondary)
                if progress.unidentified != nil { Text("출처가 없어 어느 앱의 자동화인지는 확인할 수 없어요.").font(.footnote) }
                Text(receipt.detail(for: source))
                if !state.book.inbox.isEmpty { NavigationLink("거래 제안 보기") { InboxView() } }
            } else {
                Text("자동화를 켜고 실행 전 확인을 끈 뒤 실제 거래 알림을 받아 보세요. 편집기의 실행 버튼으로는 알림 내용이 전달되지 않아요.")
            }
            if progress.latest == nil {
                shortcutControls
            }
            DisclosureGroup("설명 칸이 없거나 제안이 안 와요", isExpanded: $showManual) {
                if progress.latest != nil { shortcutControls }
                steps
                Button("동작 이름 복사") {
                    copy(ShortcutSource.action)
                    warning = "금융 알림 기록을 복사했어요."
                }
            }
            Button("연결 방법 다시 선택") {
                adjusting = true
                manual = true
            }
        } footer: {
            Text("기존 자동화가 있다면 새로 만들지 말고 수정하세요. 자동화는 단축어 앱에서 끄거나 지울 수 있어요.")
        }
    }
    @ViewBuilder private var shortcutControls: some View {
        if let attempt = progress.attempt, attempt.method == .description {
            Button("만든 단축어 편집하기") { open(attempt.editURL(for: source)) }
            if let instruction = source.instruction {
                Button("설명 다시 복사") {
                    copy(instruction)
                    warning = "설명을 복사했어요. 기존 단축어 편집기에 붙여넣으세요."
                }
            }
        }
        Button("단축어 앱으로 돌아가기") { open(ShortcutSource.resume) }
    }

    private func copy(_ value: String) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: value]],
            options: [
                .localOnly: true, .expirationDate: Date().addingTimeInterval(600),
            ])
    }
    private func start(_ method: SetupMethod, url: URL, copy text: String? = nil) {
        #if DEBUG
            if !ProcessInfo.processInfo.arguments.contains("-mockShortcutLaunch"), let text { copy(text) }
        #else
            if let text { copy(text) }
        #endif
        var next = attempts
        next[selection] = SetupAttempt(method: method, started: Date(), createdName: source.shortcutName)
        guard let encoded = try? JSONEncoder().encode(next) else { return }
        let previous = stored
        stored = encoded
        adjusting = false
        warning = nil
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-mockShortcutLaunch") { return }
        #endif
        openURL(url) { ok in
            if !ok {
                stored = previous
                warning = "단축어를 열지 못했어요. 단축어 앱 설치 여부를 확인하고 직접 열어 주세요."
            }
        }
    }
    private func open(_ url: URL) {
        openURL(url) { ok in if !ok { warning = "단축어 앱의 보관함에서 기존 단축어를 열어 주세요." } }
    }
}

private struct ShortcutActivityView: View {
    let receipt: ShortcutReceipt
    let source: String
    let now: Date

    var body: some View {
        let events = receipt.recent(at: now)
        Section {
            LabeledContent("마지막 실행", value: Seoul.stamp(receipt.time, now: now))
            stamp("내용을 받은 시간", receipt.lastInput)
            stamp("제안을 저장한 시간", receipt.lastRecorded)
            stamp("겹치는 거래를 찾은 시간", receipt.lastDuplicate)
            if receipt.activity != nil {
                DisclosureGroup("최근 24시간 · 제안 \(events.filter(\.stored).count)건 저장") {
                    LabeledContent("최근 알림 본문", value: receipt.bodyPresent ? "전달됨" : "비어 있음")
                    if source != ShortcutSource.sms.rawValue {
                        LabeledContent("최근 알림 제목", value: receipt.titlePresent ? "전달됨" : "비어 있음")
                    }
                    LabeledContent("실행", value: "\(events.count)건")
                    LabeledContent("겹쳐 보이는 거래", value: "\(events.filter { $0.outcome == .duplicate }.count)건")
                    LabeledContent(
                        "같은 알림 다시 수신", value: "\(events.filter { $0.outcome == .repeated }.count)건")
                    LabeledContent("내용 없음", value: "\(events.filter { $0.outcome == .empty }.count)건")
                    LabeledContent("거래를 찾지 못했거나 건너뜀", value: "\(events.filter { $0.outcome == .ignored }.count)건")
                    Text("겹쳐 보이는 거래도 제안에 들어가요. 같은 승인 알림을 다시 받거나 광고와 인증 문자를 받으면 새 제안을 만들지 않아요.").font(.footnote)
                }.accessibilityIdentifier("shortcutDayStats")
            }
        } header: {
            Text("\(source) · 이 기기에서 확인한 기록")
        } footer: {
            Text("단축어에서 전달받아 저장한 결과만 표시해요. 차곡이 받지 못한 알림 수는 알 수 없어요.")
        }
    }

    private func stamp(_ label: String, _ date: Date?) -> some View {
        LabeledContent(label, value: date.map { Seoul.stamp($0, now: now) } ?? "기록 없음")
    }
}
