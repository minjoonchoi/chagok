import AppIntents
import CryptoKit
import Foundation

struct RecordFinanceIntent: AppIntent {
    static var title: LocalizedStringResource = "금융 알림 기록"
    static var description = IntentDescription("선택한 금융 알림을 이 기기에 거래 제안으로 보관합니다.")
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
        var notice = Notice(
            title: heading ?? "", subtitle: subtitle ?? "", body: message ?? "",
            source: origin ?? "단축어", time: timestamp)
        // A timestamp alone cannot identify two legitimate purchases.
        if let time = timestamp, let origin, !origin.isEmpty,
            let ref = notice.text.firstMatch(of: #/승인번호\s*[:：]?\s*([0-9]{6,12})/#)
        {
            let type = notice.text.contains("취소") || notice.text.contains("환불") ? "refund" : "approved"
            let key = "\(origin)|\(Seoul.text(time,"yyyy-MM-dd"))|\(ref.1)|\(type)|\(notice.text)"
            notice.eventKey = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let input = notice
        do {
            let delivery = try await Store.shared.saveDelivery(input)
            if let request = delivery.input {
                await DeviceAssistant.shared.enrich(request)
            }
            return .result(value: delivery.message)
        } catch {
            throw LedgerError.storage
        }
    }
}
