#if !SWIFT_PACKAGE
    import Foundation
    import Testing
    import UIKit
    @testable import Haru

    // No library permission and no real financial screenshot are needed for this Vision test.
    @Test @MainActor func nativeKoreanVisionReceipt() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1125, height: 1200), format: format)
        let data = image.pngData { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1125, height: 1200))
            let lines = ["2026년 12월 16일", "봄식당    -12,500원", "잔액 932,500원", "월급    +960,000원"]
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(
                    at: CGPoint(x: 80, y: 100 + 200 * CGFloat(i)),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 64), .foregroundColor: UIColor.black])
            }
        }
        let items = try await VisionReader.scan(
            data, profile: .toss, base: noon, page: 1, prefs: Preferences())
        #expect(items.count == 2)
        #expect(items.map { $0.row.value } == [12500, 960000])
        #expect(items.map { $0.row.kind } == [.expense, .income])
        #expect(items.first?.row.key == "봄식당")
    }
#endif
