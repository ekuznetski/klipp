import AppKit
import Metal
import QuartzCore

/// Draws the glass lens of the loupe into a CAMetalLayer. The frozen frame is uploaded
/// once per capture as a texture; a mouse move only draws one tiny frame with new uniforms.
@MainActor
final class LoupeGlassRenderer {
    /// Matches `GlassUniforms` in LoupeGlass.metal.
    private struct Uniforms {
        var cursorPx: SIMD2<Float>
        var pxPerViewPoint: Float
        var radiusPoints: Float
        var zoom: Float
        var glass: Float
    }

    let layer = CAMetalLayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var texture: MTLTexture?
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

        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.maximumDrawableCount = 3
        // The new frame must land in the same Core Animation transaction as the frame move.
        layer.presentsWithTransaction = true
    }

    /// Uploads the frame as raw pixels in its own colour space and tags the layer with that space,
    /// so Core Animation converts the rim exactly like it converts the CGImage layers around it.
    func setImage(_ image: CGImage, scale: CGFloat) {
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: side * scale, height: side * scale)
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
            layer.colorspace = space
            texture = buffer.makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: bytesPerRow)
            return
        }
        texture = nil
    }

    func releaseImage() { texture = nil }

    /// Draws the rim for a loupe centred on `cursorPx` (image pixels, top left origin).
    func draw(cursorPx: CGPoint, pxPerViewPoint: CGFloat, zoom: CGFloat, glass: Bool) {
        guard let texture, let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = Uniforms(cursorPx: SIMD2(Float(cursorPx.x), Float(cursorPx.y)),
                                pxPerViewPoint: Float(pxPerViewPoint), radiusPoints: Float(side / 2),
                                zoom: Float(zoom), glass: glass ? 1 : 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.commit()
        // With presentsWithTransaction the drawable is presented once the buffer is scheduled.
        buffer.waitUntilScheduled()
        drawable.present()
    }
}
