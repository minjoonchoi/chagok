import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CaptureView: View {
    @Environment(\.chagokTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Wallet.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var filePicker = false
    @State private var reconciliation: StatementReview?
    @State private var photos: [PhotosPickerItem] = []
    @State private var profile = CaptureProfile.automatic
    @State private var ids: Set<UUID>?
    @State private var progress = 0
    @State private var failures: [String] = []
    @State private var saving = false
    @State private var error: String?
    @State private var scanTask: Task<Void, Never>?
    @State private var sceneHidden = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let ids {
                InboxView(initialIDs: ids, photos: photos, failures: failures)
            } else {
                List {
                    Section {
                        Picker("금융 앱", selection: $profile) {
                            ForEach(CaptureProfile.allCases) { Text($0.rawValue).tag($0) }
                        }.disabled(progress > 0)
                        LabeledContent("사진에 연도가 없을 때", value: Seoul.text(state.month, "yyyy년 M월 기준"))
                        PhotosPicker(
                            selection: $photos, maxSelectionCount: 10, selectionBehavior: .ordered,
                            matching: .images
                        ) {
                            HStack(spacing: 12) {
                                if !typeSize.isAccessibilitySize {
                                    SceneFriend(scene: .capture).frame(width: 60, height: 56)
                                }
                                Text("거래 내역 사진 선택")
                            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }.accessibilityIdentifier("choosePhotos").disabled(progress > 0)
                        Button("카드 명세서 선택", systemImage: "doc.text") { filePicker = true }.disabled(
                            progress > 0)
                    } header: {
                        Text("사진은 최대 10장, 명세서는 파일 1개")
                    } footer: {
                        Text(
                            "날짜와 금액이 보이는 내역을 골라 주세요. 확인하고 확정한 거래만 기록해요. PDF는 잠금이 없는 10쪽까지, CSV와 TSV는 이용일·가맹점명·이용금액 열이 필요해요."
                        )
                    }
                    if progress > 0 {
                        ProgressView(
                            photos.isEmpty ? "명세서 읽는 중" : "사진 \(progress) / \(photos.count) 읽는 중",
                            value: Double(progress - 1),
                            total: Double(max(1, photos.count)))
                        Button("그만 읽기") {
                            scanTask?.cancel()
                            clear()
                        }
                    }
                    ForEach(failures, id: \.self) { note in Text(note).font(.footnote) }
                    if saving { ProgressView("거래 제안을 모으고 있어요") }
                }.navigationTitle("거래 가져오기").navigationBarTitleDisplayMode(.inline)
            }
        }
        .disabled(saving)
        .fileImporter(
            isPresented: $filePicker, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .pdf]
        ) { result in
            guard case let .success(url) = result else { return }
            readFile(url)
        }
        .sheet(item: $reconciliation, onDismiss: { if ids == nil && !saving { photos = [] } }) { review in
            StatementComparison(review: review) { selected in
                reconciliation = nil
                scanTask = Task { await stage(selected) }
            }
        }
        .onChange(of: photos) { if !photos.isEmpty && ids == nil { readPhotos() } }
        .onChange(of: phase) { sceneHidden = phase != .active }
        .onDisappear { scanTask?.cancel() }
        .alert(
            "가져오기를 완료하지 못했어요", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
        ) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .overlay { if sceneHidden { Color(uiColor: .systemBackground).ignoresSafeArea() } }
        .onAppear {
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-demoCapture") && ids == nil && !saving {
                    let lines = [
                        Seoul.text(Date(), "yyyy년 M월 d일"), "봄식당 −12,500원", "봄식당 −12,500원", "김민수 송금 30,000원",
                    ]
                    let data = lines.enumerated().map {
                        CaptureText(text: $0.element, x: 0, y: Double($0.offset) * 0.1, height: 0.04)
                    }
                    let batch = CaptureParser.parse(
                        data, profile: .toss, base: state.month, page: 1, prefs: state.book.prefs)
                    Task { await stage(batch) }
                }
            #endif
        }
    }
    private func readFile(_ url: URL) {
        scanTask?.cancel()
        clear()
        progress = 1
        scanTask = Task {
            do {
                let input = try await StatementFile.read(url, base: state.month, prefs: state.book.prefs)
                guard !Task.isCancelled else { return }
                reconciliation = StatementReview(input, book: state.book)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? StatementIssue)?.rawValue ?? "파일을 읽지 못했어요. 이 기기에 저장한 파일을 다시 선택해 주세요."
            }
            progress = 0
        }
    }
    private func clear() {
        photos = []
        ids = nil
        failures = []
        progress = 0
    }
    private func readPhotos() {
        scanTask?.cancel()
        progress = 1
        failures = []
        let batch = photos
        let month = state.month
        scanTask = Task {
            var rows = [Candidate]()
            for (i, photo) in batch.enumerated() {
                guard !Task.isCancelled else { return }
                progress = i + 1
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        throw CaptureError.unreadable
                    }
                    let parsed = try await VisionReader.scan(
                        data, profile: profile, base: month, page: i + 1, prefs: state.book.prefs)
                    guard !Task.isCancelled else { return }
                    if parsed.isEmpty {
                        failures.append("사진 \(i+1) · 거래를 찾지 못했어요. 날짜·금액이 보이는 더 선명한 캡처로 시도하세요.")
                    }
                    let uncertain = parsed.filter { !$0.warnings.isEmpty }.count
                    if uncertain > 0 {
                        failures.append("사진 \(i+1) · \(parsed.count)건을 찾았어요. \(uncertain)줄은 사진과 비교해 주세요.")
                    }
                    rows += parsed
                } catch {
                    guard !Task.isCancelled else { return }
                    failures.append("사진 \(i+1) · " + ((error as? CaptureError) ?? .unreadable).rawValue)
                }
            }
            if rows.isEmpty {
                photos = []
            } else {
                let review = StatementReview(Statement(rows: rows), book: state.book)
                if review.matched.isEmpty { await stage(review.pending) } else { reconciliation = review }
            }
            progress = 0
        }
    }
    private func stage(_ rows: [Candidate]) async {
        guard !saving && !Task.isCancelled else { return }
        saving = true
        defer { saving = false }
        do {
            let proposed = try await Store.shared.update { try $0.proposeCaptures(rows) }
            await state.refresh()
            ids = proposed
            saving = false
            // A scan can be closed immediately. No model request delays the first review.
            var visualReads = 0
            for candidate in rows {
                guard !Task.isCancelled else { break }
                guard let row = state.book.item(candidate.id),
                    let input = ProposalInput(row, captureLine: candidate.modelLine)
                else { continue }
                let page = candidate.page - 1
                if visualReads < 5, DeviceAssistant.available, !candidate.nearby.isEmpty,
                    photos.indices.contains(page), let y = candidate.imageY,
                    let data = try? await photos[page].loadTransferable(type: Data.self)
                {
                    visualReads += 1
                    let options = candidate.nearby
                    if let name = await DeviceAssistant.readName(data, options: options, y: y),
                        let evidence = candidate.modelLine, options.contains(where: { $0.text == name }),
                        let scoped = ProposalInput(row, captureLine: evidence + " " + name), !Task.isCancelled
                    {
                        _ = try? await Store.shared.update {
                            try $0.applyHint(ProposalHint(merchant: name), to: scoped)
                        }
                        continue
                    }
                }
                await DeviceAssistant.shared.enrich(input)
            }
        } catch {
            self.error = "아직 등록되지 않았어요. 사진을 다시 선택해 주세요."
            photos = []
        }
    }
}

struct OriginalCaptures: View {
    let photos: [PhotosPickerItem]
    let focusPage: Int
    let focusY: Double?
    let counts: [Int: Int]
    @State private var index = 0
    @State private var image: UIImage?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body: some View {
        NavigationStack {
            VStack {
                Picker("사진", selection: $index) {
                    ForEach(photos.indices, id: \.self) { Text("사진 \($0+1)").tag($0) }
                }
                if let image, phase == .active {
                    Text("사진 " + String(index + 1) + " · 남은 제안 " + String(counts[index + 1] ?? 0) + "건")
                        .font(.subheadline)
                    ScrollViewReader { proxy in
                        ScrollView {
                            Image(uiImage: image).resizable().scaledToFit()
                                .overlay {
                                    if index + 1 == focusPage, let y = focusY {
                                        GeometryReader { rect in
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(Color.accentColor, lineWidth: 3)
                                                .frame(
                                                    width: rect.size.width - 6,
                                                    height: max(32, rect.size.height * 0.055)
                                                )
                                                .position(
                                                    x: rect.size.width / 2, y: rect.size.height * CGFloat(y)
                                                )
                                                .accessibilityLabel("사진에서 이 금액이 있는 곳")
                                        }
                                    }
                                }
                                .id("photo")
                        }
                        .onAppear {
                            if index + 1 == focusPage, let y = focusY {
                                proxy.scrollTo("photo", anchor: UnitPoint(x: 0.5, y: CGFloat(y)))
                            }
                        }
                    }
                } else if failed {
                    Text("원본을 열지 못했어요.")
                } else {
                    ProgressView()
                }
            }.onAppear { index = max(0, focusPage - 1) }
                .navigationTitle("원본 확인").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
                .task(id: index) {
                    image = nil
                    failed = false
                    guard photos.indices.contains(index) else { return }
                    let data = try? await photos[index].loadTransferable(type: Data.self)
                    if !Task.isCancelled {
                        image = data.flatMap { UIImage(data: $0) }
                        failed = image == nil
                    }
                }
        }
    }
}
