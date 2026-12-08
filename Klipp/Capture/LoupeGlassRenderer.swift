import AppKit
import KlippCore
import Metal
import QuartzCore

/// Draws the glass lens of the loupe with Metal into an offscreen texture and shows each finished
/// frame as an immutable CGImage in a plain layer. The frozen frame is uploaded once per capture
/// as a texture; a mouse move only draws one tiny frame with new uniforms.
///
/// Not a CAMetalLayer: its first drawable in a freshly shown overlay window blocked the main thread
/// for 60-100 ms waiting for the render server, and that first frame was dropped anyway. Plain
/// contents travel in the caller's transaction with the loupe move, so frame and position land
/// together and nothing waits for the server.
@MainActor
final class LoupeGlassRenderer {
    /// Matches `GlassUniforms` in LoupeGlass.metal.
    private struct Uniforms {
        var cursorPx: SIMD2<Float>
        var pxPerViewPoint: Float
        var radiusPoints: Float
        var zoom: Float
        var glass: Float
        var material: Float
        var lightness: Float
    }

    let layer = CALayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var texture: MTLTexture?
    /// The render target; read back into a fresh CGImage after each frame.
    private var target: MTLTexture?
    /// The space the frame was uploaded in; the rim images carry it too.
    private var colorSpace: CGColorSpace?
    private let side: CGFloat

    init?(side: CGFloat, library: MTLLibrary? = nil) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = library ?? device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "glassVertex"),
              let fragment = library.makeFunction(name: "glassFragment") else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.side = side
    }

    /// Uploads the frame as raw pixels in its own colour space; the rim images carry that space,
    /// so Core Animation converts the rim exactly like it converts the CGImage layers around it.
    func setImage(_ image: CGImage, scale: CGFloat) {
        layer.contentsScale = scale
        let pixels = Int((side * scale).rounded())
        let targetDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixels,
                                                                        height: pixels, mipmapped: false)
        targetDescriptor.usage = .renderTarget
        targetDescriptor.storageMode = .shared
        target = device.makeTexture(descriptor: targetDescriptor)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: image.width,
                                                                  height: image.height, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        // The bitmap context draws straight into the buffer that backs the texture: one allocation.
        let alignment = device.minimumLinearTextureAlignment(for: .bgra8Unorm)
        let bytesPerRow = (image.width * 4 + alignment - 1) / alignment * alignment
        guard let buffer = device.makeBuffer(length: bytesPerRow * image.height, options: .storageModeShared) else {
            texture = nil
            return
        }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let spaces = [image.colorSpace, sRGB].compactMap { $0 }
        for space in spaces {
            guard let context = CGContext(data: buffer.contents(), width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                                              | CGBitmapInfo.byteOrder32Little.rawValue) else { continue }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            colorSpace = space
            texture = buffer.makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: bytesPerRow)
            return
        }
        texture = nil
    }

    /// Brightness and busyness of the frame on a circle (image pixels): the mean luma (0-1) and its
    /// standard deviation. `dimmed` says whether the overlay's 50% dim covers a point.
    func backdrop(center: CGPoint, radius: CGFloat, dimmed: (CGPoint) -> Bool) -> (luma: CGFloat, spread: CGFloat)? {
        guard let texture, let buffer = texture.buffer else { return nil }
        let bytes = buffer.contents().assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = texture.bufferBytesPerRow
        var values: [CGFloat] = []
        values.reserveCapacity(Self.backdropSamples)
        for i in 0..<Self.backdropSamples {
            let angle = CGFloat(i) / CGFloat(Self.backdropSamples) * 2 * .pi
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            let x = Int(point.x), y = Int(point.y)
            guard x >= 0, y >= 0, x < texture.width, y < texture.height else { continue }
            let pixel = bytes + y * bytesPerRow + x * 4  // B, G, R, X
            let luma = (0.0722 * CGFloat(pixel[0]) + 0.7152 * CGFloat(pixel[1]) + 0.2126 * CGFloat(pixel[2])) / 255
            values.append(dimmed(point) ? luma * 0.5 : luma)
        }
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / CGFloat(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / CGFloat(values.count)
        return (mean, variance.squareRoot())
    }

    private static let backdropSamples = 64

    func releaseImage() {
        texture = nil
        target = nil
        layer.contents = nil
    }

    /// Draws the rim for a loupe centred on `cursorPx` (image pixels, top left origin) and sets it
    /// as the layer contents. Call inside the transaction that moves the loupe.
    func draw(cursorPx: CGPoint, pxPerViewPoint: CGFloat, zoom: CGFloat, glass: Bool, material: CGFloat,
              lightness: CGFloat) {
        guard let texture, let target, let colorSpace, let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = Uniforms(cursorPx: SIMD2(Float(cursorPx.x), Float(cursorPx.y)),
                                pxPerViewPoint: Float(pxPerViewPoint), radiusPoints: Float(side / 2),
                                zoom: Float(zoom), glass: glass ? 1 : 0, material: Float(material),
                                lightness: Float(lightness))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        let committed = DispatchTime.now().uptimeNanoseconds
        buffer.commit()
        // One triangle into a 240 px square: the wait keeps the rim in the same transaction as the
        // loupe move, the pointer and the guides.
        buffer.waitUntilCompleted()
        // The wait blocks the main thread: a busy GPU shows up here as a stalled overlay.
        let waited = elapsedMs(since: committed)
        if waited >= Int(CaptureTrace.stallMs) {
            Log.capture.notice("loupe GPU wait \(waited, privacy: .public) ms")
        }
        // Fresh pixels for every frame: an image the render server may still be reading is never
        // written again.
        let bytesPerRow = target.width * 4
        var pixels = Data(count: bytesPerRow * target.height)
        pixels.withUnsafeMutableBytes { raw in
            target.getBytes(raw.baseAddress!, bytesPerRow: bytesPerRow,
                            from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: target.width, height: target.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: bytesPerRow, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else { return }
        layer.contents = image
    }
}
