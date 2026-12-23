import AppIntents
import CryptoKit
import Foundation

struct RecordFinanceIntent: AppIntent {
    static var title: LocalizedStringResource = "금융 알림 기록"
    static var description = IntentDescription("선택한 여러 금융 앱의 알림에서 거래를 찾아 이 iPhone에 제안으로 저장합니다.")
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "제목") var heading: String?
    @Parameter(title: "부제") var subtitle: String?
    @Parameter(title: "본문") var message: String?
    @Parameter(title: "출처") var origin: String?
    @Parameter(title: "시각") var timestamp: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$message)에서 금융 알림 기록") {
            \.$heading
            \.$subtitle
            \.$origin
            \.$timestamp
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let received = Date()
        let appName = (origin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var notice = Notice(
            title: heading ?? "", subtitle: subtitle ?? "", body: message ?? "",
            source: appName.isEmpty ? "단축어" : appName, time: timestamp)
        // A timestamp alone cannot identify two legitimate purchases.
        if let time = timestamp, !appName.isEmpty,
            let ref = notice.text.firstMatch(of: #/승인번호\s*[:：]?\s*([0-9]{6,12})/#)
        {
            let type = notice.text.contains("취소") || notice.text.contains("환불") ? "refund" : "approved"
            let key = "\(appName)|\(Seoul.text(time,"yyyy-MM-dd"))|\(ref.1)|\(type)|\(notice.text)"
            notice.eventKey = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        // No database or store lock during inference. Established transaction formats
        // and explicit exclusions never enter this preflight. Store rechecks the original.
        let probe = Parser.screeningInput(notice, now: received)
        var answer: ProposalHint?
        if let probe {
            answer = await DeviceAssistant.timedExtraction(probe, seconds: 2)
            notice.screen(with: answer)
        }
        let input = notice
        do {
            let delivery = try await Store.shared.saveDelivery(input, now: received)
            if let request = delivery.input {
                if let probe {
                    if probe.context == request.context && probe.amounts == request.amounts && probe.names == request.names {
                        await DeviceAssistant.shared.apply(answer, to: request)
                    }
                } else {
                    await DeviceAssistant.shared.enrich(request)
                }
            }
            return .result(value: delivery.message)
        } catch {
            throw LedgerError.storage
        }
    }
}
