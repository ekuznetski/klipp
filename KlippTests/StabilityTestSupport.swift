import CoreGraphics
import Foundation
@testable import KlippCore

/// Deterministic generator so a failing random test reproduces.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension CGFloat {
    var isSane: Bool { isFinite }
}

extension CGRect {
    /// All four components are finite numbers (not null, not infinite, not NaN).
    var allFinite: Bool { origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite }
}

extension CGPoint {
    var allFinite: Bool { x.isFinite && y.isFinite }
}

func stabilityImage(_ w: Int, _ h: Int, gray: CGFloat = 0.5, alpha: CGFloat = 1) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
    if alpha > 0 {
        ctx.setFillColor(CGColor(gray: gray, alpha: alpha))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    }
    return ctx.makeImage()!
}

func stabilityTempFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("klipp-stability-\(UUID().uuidString)")
}
