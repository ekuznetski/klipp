import CoreGraphics

/// Joins several screenshots into one image, for chats that take a single attachment.
public enum Stitch {
    public enum Direction: Sendable { case vertical, horizontal }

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
