import CoreGraphics
import Foundation
import Vision

/// Recognises text in a screenshot on this Mac with Vision (no network), for "copy text".
public enum TextRecognizer {
    /// The text in `image` (or in `region` of it, pixels, top-left origin), line by line from the
    /// top. Russian and English are tried; Vision picks per line.
    public static func recognize(_ image: CGImage, region: CGRect? = nil) throws -> String {
        var target = image
        if let region {
            let r = region.standardized.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard r.width >= 1, r.height >= 1, let part = image.cropping(to: r) else { return "" }
            target = part
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: target).perform([request])
        let lines = (request.results ?? [])
            // Vision's boxes are bottom-left based: higher maxY is higher on screen.
            .sorted { a, b in
                abs(a.boundingBox.midY - b.boundingBox.midY) > 0.01 ? a.boundingBox.midY > b.boundingBox.midY
                                                                    : a.boundingBox.minX < b.boundingBox.minX
            }
            .compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }
}
