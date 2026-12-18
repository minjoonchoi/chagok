import Foundation
import ImageIO
import Vision

enum VisionReader {
    // Read one photo at a time off the main actor. Transform EXIF orientation before OCR.
    static func scan(_ data: Data, profile: CaptureProfile, base: Date, page: Int, prefs: Preferences)
        async throws -> [Candidate]
    {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 7200,
                    ] as CFDictionary)
            else { throw CaptureError.unreadable }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let available = try request.supportedRecognitionLanguages()
            guard let korean = available.first(where: { $0.hasPrefix("ko") }) else {
                throw CaptureError.language
            }
            request.recognitionLanguages = [korean] + available.filter { $0 == "en-US" }
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            try Task.checkCancellation()
            let blocks = (request.results ?? []).compactMap { observation -> CaptureText? in
                guard let token = observation.topCandidates(1).first else { return nil }
                let rect = observation.boundingBox
                return CaptureText(
                    text: token.string, x: Double(rect.minX), y: 1 - Double(rect.midY),
                    height: Double(rect.height), confidence: Double(token.confidence))
            }
            return CaptureParser.parse(blocks, profile: profile, base: base, page: page, prefs: prefs)
        }
    }
}
