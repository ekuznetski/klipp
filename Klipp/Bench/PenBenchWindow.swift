import AppKit

/// Side-by-side comparison of pen smoothing variants. Draw in any panel: the same raw input is
/// rendered by every variant, so both the feel while drawing and the final shape can be compared.
final class PenBenchWindow: NSWindow {
    private let model = PenBenchModel()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        title = "Klipp Pen Bench"
        isReleasedWhenClosed = false

        let canvases = PenVariant.allCases.map { PenBenchCanvas(variant: $0, model: model) }
        model.onChange = { canvases.forEach { $0.needsDisplay = true } }

        let grid = NSGridView(views: [Array(canvases[0..<3]), Array(canvases[3..<6])])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.xPlacement = .fill
        grid.yPlacement = .fill

        let slider = NSSlider(value: model.strength, minValue: 0, maxValue: 1,
                              target: self, action: #selector(strengthChanged(_:)))
        slider.widthAnchor.constraint(equalToConstant: 300).isActive = true
        let width = NSSlider(value: model.lineWidth, minValue: 1, maxValue: 12,
                             target: self, action: #selector(widthChanged(_:)))
        width.widthAnchor.constraint(equalToConstant: 160).isActive = true
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearStrokes))
        let controls = NSStackView(views: [NSTextField(labelWithString: "Strength"), slider,
                                           NSTextField(labelWithString: "Width"), width, clear])

        let stack = NSStackView(views: [controls, grid])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        contentView = stack
        setContentSize(stack.fittingSize)
        center()
    }

    @objc private func strengthChanged(_ sender: NSSlider) { model.strength = sender.doubleValue }
    @objc private func widthChanged(_ sender: NSSlider) { model.lineWidth = sender.doubleValue }
    @objc private func clearStrokes() { model.strokes = []; model.active = nil }
}

enum PenVariant: CaseIterable {
    case raw, lazyBrush, exponential, simplified, freehand, freehandPressure

    var title: String {
        switch self {
        case .raw: "1. Raw (no smoothing)"
        case .lazyBrush: "2. Lazy brush + curve"
        case .exponential: "3. Exponential + curve"
        case .simplified: "4. Simplify + curve"
        case .freehand: "5. perfect-freehand, even width"
        case .freehandPressure: "6. perfect-freehand, speed pressure"
        }
    }
}

final class PenBenchModel {
    var strokes: [[CGPoint]] = [] { didSet { onChange?() } }
    var active: [CGPoint]? { didSet { onChange?() } }
    var strength = 0.5 { didSet { onChange?() } }
    var lineWidth = 4.0 { didSet { onChange?() } }
    var onChange: (() -> Void)?
}

final class PenBenchCanvas: NSView {
    private let variant: PenVariant
    private let model: PenBenchModel

    init(variant: PenVariant, model: PenBenchModel) {
        self.variant = variant
        self.model = model
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 360).isActive = true
        heightAnchor.constraint(equalToConstant: 300).isActive = true
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) { model.active = [location(event)] }
    override func mouseDragged(with event: NSEvent) { model.active?.append(location(event)) }
    override func mouseUp(with event: NSEvent) {
        if let stroke = model.active, stroke.count > 1 { model.strokes.append(stroke) }
        model.active = nil
    }

    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        (variant.title as NSString).draw(at: CGPoint(x: 8, y: 6),
                                         withAttributes: [.foregroundColor: NSColor.darkGray,
                                                          .font: NSFont.boldSystemFont(ofSize: 12)])

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let color = NSColor.systemRed.cgColor
        for stroke in model.strokes + [model.active].compactMap({ $0 }) {
            render(stroke, last: !(model.active.map { $0 == stroke } ?? false), ctx: ctx, color: color)
        }
    }

    private func render(_ points: [CGPoint], last: Bool, ctx: CGContext, color: CGColor) {
        let s = model.strength
        let w = model.lineWidth
        switch variant {
        case .raw, .lazyBrush, .exponential, .simplified:
            let path: CGPath
            switch variant {
            case .lazyBrush: path = StrokeSmoothing.catmullRomPath(StrokeSmoothing.lazyBrush(points, radius: s * 40))
            case .exponential: path = StrokeSmoothing.catmullRomPath(StrokeSmoothing.exponential(points, alpha: 1 - 0.92 * s))
            case .simplified: path = StrokeSmoothing.catmullRomPath(StrokeSmoothing.simplify(points, epsilon: s * 6))
            default:
                let p = CGMutablePath()
                p.addLines(between: points)
                path = p
            }
            ctx.addPath(path)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        case .freehand, .freehandPressure:
            var o = PerfectFreehand.Options()
            o.size = variant == .freehand ? w : 1 + w * 1.5
            o.thinning = variant == .freehand ? 0 : 0.65
            o.simulatePressure = variant == .freehandPressure
            o.smoothing = 0.5
            o.streamline = s * 0.95
            o.last = last
            ctx.addPath(PerfectFreehand.path(points, o))
            ctx.setFillColor(color)
            ctx.fillPath()
        }
    }
}
