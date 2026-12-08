import CoreGraphics
import Foundation

/// Joins several screenshots into one image, for chats that take a single attachment.
public enum Stitch {
    public enum Direction: String, Codable, Sendable { case vertical, horizontal }

    /// What a stitched screenshot was joined from (`stitch.json` beside it, the parts as
    /// `part-N.png`), so its gap can change later.
    public struct Info: Codable, Equatable, Sendable {
        public var direction: Direction
        public var gap: Int
        /// Pixel length of each part along the direction, in order.
        public var lengths: [Int]
        public init(direction: Direction, gap: Int, lengths: [Int]) {
            (self.direction, self.gap, self.lengths) = (direction, gap, lengths)
        }

        /// Where each part starts along the direction, from the top or the left edge.
        public func starts(gap: Int) -> [Int] {
            var at = 0
            return lengths.map { length in defer { at += length + gap }; return at }
        }
    }

    /// The annotations after the gap changes from `info.gap` to `gap`. Each shape moves with the part
    /// its centre is on (a gap belongs to the part above or left of it), and so does each crop edge,
    /// so a note on the third screenshot stays on the third screenshot.
    public static func regap(_ document: AnnotationDocument, info: Info, to gap: Int,
                             bounds: (Annotation) -> CGRect) -> AnnotationDocument {
        let starts = info.starts(gap: info.gap)
        let step = CGFloat(gap - info.gap)
        let vertical = info.direction == .vertical
        func shift(at along: CGFloat) -> CGFloat {
            let part = starts.lastIndex { CGFloat($0) <= along } ?? 0
            return CGFloat(part) * step
        }
        var moved = document
        moved.shapes = document.shapes.map { shape in
            let b = bounds(shape)
            let d = shift(at: vertical ? b.midY : b.midX)
            return shape.moved(by: vertical ? CGVector(dx: 0, dy: d) : CGVector(dx: d, dy: 0))
        }
        if let crop = document.crop {
            let (lo, hi) = vertical ? (crop.minY, crop.maxY) : (crop.minX, crop.maxX)
            // The far edge sits just past its part: measured a hair inside so it moves with that part.
            let (newLo, newHi) = (lo + shift(at: lo), hi + shift(at: hi - 0.5))
            moved.crop = vertical
                ? CGRect(x: crop.minX, y: newLo, width: crop.width, height: newHi - newLo)
                : CGRect(x: newLo, y: crop.minY, width: newHi - newLo, height: crop.height)
        }
        return moved
    }

    /// Gaps between the screenshots offered in the menu, in pixels, and the one used until another
    /// is picked.
    public static let gaps = [0, 12, 24, 48]
    public static let defaultGap = 24

    /// The images in order, `gap` pixels apart on `background`. Each keeps its own size; narrower
    /// (or, side by side, shorter) ones are centred across. Nil when there is nothing to join or
    /// the result would exceed `maxSide` pixels.
    public static func join(_ images: [CGImage], direction: Direction, gap: Int, background: CGColor,
                            maxSide: Int = 16_384) -> CGImage? {
        guard !images.isEmpty else { return nil }
        let along = images.reduce(0) { $0 + (direction == .vertical ? $1.height : $1.width) } + gap * (images.count - 1)
        let across = images.map { direction == .vertical ? $0.width : $0.height }.max() ?? 0
        let (w, h) = direction == .vertical ? (across, along) : (along, across)
        guard w > 0, h > 0, w <= maxSide, h <= maxSide,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(background)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var offset = 0
        for image in images {
            let rect: CGRect
            switch direction {
            case .vertical:
                // CoreGraphics counts y from the bottom: the first image goes on top.
                rect = CGRect(x: (across - image.width) / 2, y: h - offset - image.height, width: image.width, height: image.height)
                offset += image.height + gap
            case .horizontal:
                rect = CGRect(x: offset, y: (across - image.height) / 2, width: image.width, height: image.height)
                offset += image.width + gap
            }
            ctx.draw(image, in: rect)
        }
        return ctx.makeImage()
    }
}
