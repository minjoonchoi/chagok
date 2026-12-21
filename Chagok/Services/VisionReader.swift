import CoreGraphics
import Foundation
import ImageIO
import Vision

enum VisionReader {
    // Read one photo at a time off the main actor. Transform EXIF orientation before OCR.
    static func scan(_ data: Data, profile: CaptureProfile, base: Date, page: Int, prefs: Preferences)
        async throws -> [Candidate]
    {
        let blocks = try await recognize(data)
        return CaptureParser.parse(blocks, profile: profile, base: base, page: page, prefs: prefs)
    }
    static func recognize(_ data: Data) async throws -> [CaptureText] {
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
                    height: Double(rect.height), confidence: Double(token.confidence),
                    width: Double(rect.width))
            }
            return blocks
        }
    }
}

extension VisionReader {
    // The model only sees whitelisted text regions on a white strip and an amount position marker.
    // All surrounding pixels (numbers, balances and unrelated rows) stay hidden.
    static func evidence(_ data: Data, options: [CaptureText], y: Double) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 3200,
                ] as CFDictionary)
        else { return nil }
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let center = CGFloat(y) * h
        let half = min(h * 0.09, w / 2)
        guard
            let canvas = CGContext(
                data: nil, width: image.width, height: Int(half * 2),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: w, height: 2 * half))
        for item in options where item.width > 0 {
            let rect = CGRect(
                x: CGFloat(item.x) * w, y: CGFloat(item.y - item.height / 2) * h,
                width: CGFloat(item.width) * w, height: CGFloat(item.height) * h)
            guard let part = image.cropping(to: rect) else { continue }
            canvas.draw(
                part,
                in: CGRect(
                    x: rect.minX, y: half + center - rect.maxY,
                    width: rect.width, height: rect.height))
        }
        canvas.setFillColor(gray: 0, alpha: 1)
        canvas.fill(CGRect(x: w * 0.92, y: half - 4, width: w * 0.08, height: 8))
        return canvas.makeImage()
    }
}
