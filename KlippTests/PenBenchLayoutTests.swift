import AppKit
import Testing
@testable import Klipp

@MainActor
struct PenBenchLayoutTests {
    @Test func canvasesHaveDrawableArea() {
        let window = PenBenchWindow()
        window.contentView?.layoutSubtreeIfNeeded()
        var canvases: [NSView] = []
        func collect(_ v: NSView) { if v is PenBenchCanvas { canvases.append(v) }; v.subviews.forEach(collect) }
        collect(window.contentView!)
        #expect(canvases.count == 6)
        #expect(canvases.allSatisfy { $0.frame.width == 360 && $0.frame.height == 300 })
    }
}
