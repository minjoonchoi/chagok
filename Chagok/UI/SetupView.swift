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
    @State private var warning: String?
    @State private var adjusting = false
    @State private var showManual = false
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
                        SceneRabbit(scene: .shortcut).frame(width: 56, height: 52)
                    }
                    Picker("기록할 곳", selection: $selection) {
                        ForEach(ShortcutSource.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }.accessibilityIdentifier("financeSource")
                }
            } footer: {
                Text(
                    "알림은 제안으로 모으고 확정한 건만 등록해요. 토스와 카드사 중 한 곳부터 연결하세요. 여러 앱을 연결할 때는 출처에 각 앱 이름을 넣어 주세요. 겹치는 기록은 ‘거래 제안’에서 비교할 수 있어요."
                )
            }
            if progress.hasAttempt && !adjusting {
                followUp
            } else {
                if let link {
                    Section {
                        Button("준비된 단축어 추가", systemImage: "square.and.arrow.down") {
                            start(.template, url: link)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                        Text("가져오기 화면에서 선택한 앱과 동작을 확인하고 자동화를 켜세요.").font(.footnote)
                    }
                }
                if source.isNamed {
                    Picker("연결 방법", selection: $manual) {
                        Text("설명 붙여넣기").tag(false)
                        Text("직접 연결").tag(true)
                    }.pickerStyle(.segmented)
                }
                if !manual, let text = source.instruction {
                    Section {
                        Label("설명 한 번 붙여넣기", systemImage: "doc.on.clipboard").font(.headline)
                        Text(
                            "새 단축어의 설명 칸에 붙여넣으세요. 생성 결과에서 \(selection) 알림과 ‘금융 알림 기록’ 동작 하나만 있는지 보고 자동화를 켜세요."
                        )
                        Button("설명 복사하고 단축어 열기", systemImage: "arrow.up.forward.app") {
                            start(.description, url: ShortcutSource.create, copy: text)
                        }.accessibilityIdentifier("copySetup").buttonStyle(.borderedProminent).controlSize(
                            .large)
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
                        steps
                        Button("동작 이름 복사하고 단축어 열기", systemImage: "square.on.square") {
                            start(.manual, url: ShortcutSource.create, copy: ShortcutSource.action)
                        }.accessibilityIdentifier("manualSetup").buttonStyle(.borderedProminent).controlSize(
                            .large)
                    }
                }
                if adjusting {
                    Button("기존 설정으로 돌아가기") { adjusting = false }
                }
            }
            if let warning { Section { Text(warning).foregroundStyle(.secondary) } }
            Section("이 기기에서 확인한 내용") {
                if let date = state.book.prefs.lastInput {
                    Text("마지막 입력 " + Seoul.stamp(date))
                    Text(state.book.prefs.status).foregroundStyle(.secondary)
                } else {
                    Text("아직 수신한 내용이 없어요.")
                }
                Button("가상 결제로 분석해 보기") {
                    demo = Parser.parse(
                        Notice(title: "봄식당", body: "카드 승인 12,500원 누적 842,000원"), prefs: state.book.prefs,
                        now: Date())
                }.accessibilityIdentifier("demoSetup")
                if let demo { Text("예시 · " + demo.display + " · " + demo.value.won + " · " + demo.category) }
            } footer: {
                Text("예시는 장부에 저장하지 않아요. 자동화가 실제로 켜졌는지는 단축어 앱에서 확인하세요.")
            }
        }
        .navigationTitle("자동 기록 설정").navigationBarTitleDisplayMode(.inline)
        .onChange(of: selection) {
            adjusting = false
            warning = nil
            showManual = false
        }
    }

    @ViewBuilder private var steps: some View {
        Text(
            source == .sms
                ? "1. ‘메시지를 받을 때’에 금융사 발신자를 지정하세요."
                : "1. ‘알림을 받을 때’에서 \(source.isNamed ? selection : "금융 앱 한 곳")만 선택하세요.")
        Text("2. 동작 검색에 ‘금융 알림 기록’을 붙여넣고 선택하세요.")
        Text("3. 본문 칸에서 ‘\(source.mapping)’을 고르고 자동화를 켜세요. ‘단축어 입력’이 보이면 지우세요.")
        if source != .sms {
            Text("사용처나 금액이 제목에 있으면 동작을 펼쳐 ‘제목’에 ‘알림 → 제목’도 연결하세요. 부제·출처·시각은 선택 사항이에요.").font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var followUp: some View {
        Section {
            Label(
                progress.title,
                systemImage: progress.latest?.outcome == .recorded ? "checkmark.circle" : "clock"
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
                if let date = receipt.lastRecorded, date < receipt.time,
                    date >= (progress.attempt?.started ?? .distantPast)
                {
                    Text("최근 제안 " + Seoul.stamp(date)).font(.footnote)
                }
                if !state.book.inbox.isEmpty { NavigationLink("거래 제안 보기") { InboxView() } }
            } else {
                Text("선택한 앱만 대상으로 설정됐는지 확인하고 자동화를 켜세요. 다음 알림이 오면 이 화면이 갱신돼요. 편집기의 실행 버튼으로는 실제 알림을 받을 수 없어요.")
            }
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
            DisclosureGroup("설명이 없거나 자동 기록이 안 돼요", isExpanded: $showManual) {
                steps
                Button("동작 이름 복사") {
                    copy(ShortcutSource.action)
                    warning = "금융 알림 기록을 복사했어요."
                }
                Text("자동화의 앱 선택과 실행 전 확인 옵션을 점검하세요. 잠금 화면 보안 설정을 바꿀 필요는 없어요.").font(.footnote)
            }
            Button("연결 방법 다시 선택") {
                adjusting = true
                manual = true
            }
        } footer: {
            Text("기존 자동화가 있다면 새로 만들지 말고 수정하세요. 자동화는 단축어 앱에서 끄거나 지울 수 있어요.")
        }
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
