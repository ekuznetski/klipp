import AppKit
import KlippCore

/// Tools, colours, size, pen style and strength, copy. Pen controls show only for the pen tool.
@MainActor
final class EditorToolbar: NSView {
    var onTool: ((Tool) -> Void)?
    var onColor: ((RGBA) -> Void)?
    var onSize: ((SizeLevel) -> Void)?
    var onPenStyle: ((PenStyle) -> Void)?
    var onPenStrength: ((Double) -> Void)?
    var onRedactMode: ((RedactMode) -> Void)?
    private let redact = NSSegmentedControl(labels: ["Pixelate", "Solid"], trackingMode: .selectOne, target: nil, action: nil)
    var onCopy: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onClear: (() -> Void)?
    var onZoom: ((ZoomAction) -> Void)?

    enum ZoomAction { case zoomIn, zoomOut, fit, actual }

    private let undoButton = EditorToolbar.iconButton("arrow.uturn.backward", "Undo (Cmd+Z)")
    private let redoButton = EditorToolbar.iconButton("arrow.uturn.forward", "Redo (Shift+Cmd+Z)")
    private let zoomLabel = NSButton(title: "100%", target: nil, action: nil)

    private let tools = NSSegmentedControl()
    private let sizes = NSSegmentedControl(labels: ["S", "M", "L"], trackingMode: .selectOne, target: nil, action: nil)
    private let penStyle = NSPopUpButton()
    private let strength = NSSlider(value: PenStyle.defaultStrength, minValue: 0, maxValue: 1, target: nil, action: nil)
    private var swatches: [NSButton] = []
    private let penGroup = NSStackView()

    private static let toolList: [(Tool, String, String)] = [
        (.select, "cursorarrow", "Select, drag to select several (V)"),
        (.arrow, "arrow.up.right", "Arrow (A)"), (.pen, "pencil.tip", "Pen (P)"),
        (.rectangle, "rectangle", "Rectangle (R)"), (.text, "textformat", "Text (T)"),
        (.pixelate, "checkerboard.rectangle", "Hide: pixelate or solid fill (B)"),
        (.crop, "crop", "Crop, click to remove the crop (C)"),
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        tools.segmentCount = Self.toolList.count
        tools.trackingMode = .selectOne
        for (i, t) in Self.toolList.enumerated() {
            tools.setImage(NSImage(systemSymbolName: t.1, accessibilityDescription: t.2), forSegment: i)
            tools.setToolTip(t.2, forSegment: i)
            tools.setWidth(34, forSegment: i)
        }
        tools.selectedSegment = 1
        tools.target = self
        tools.action = #selector(toolChanged)

        for (i, c) in RGBA.palette.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(colorClicked(_:)))
            b.tag = i
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.backgroundColor = c.cgColor
            b.layer?.cornerRadius = 9
            b.layer?.borderColor = NSColor.separatorColor.cgColor
            b.layer?.borderWidth = 1
            b.widthAnchor.constraint(equalToConstant: 18).isActive = true
            b.heightAnchor.constraint(equalToConstant: 18).isActive = true
            swatches.append(b)
        }

        sizes.selectedSegment = 1
        sizes.target = self
        sizes.action = #selector(sizeChanged)
        sizes.toolTip = "Line width and text size"

        penStyle.addItems(withTitles: ["Smooth", "Ink", "Even"])
        penStyle.target = self
        penStyle.action = #selector(penStyleChanged)
        strength.target = self
        strength.action = #selector(strengthChanged)
        strength.widthAnchor.constraint(equalToConstant: 90).isActive = true
        strength.toolTip = "Smoothing strength"
        penGroup.setViews([penStyle, NSTextField(labelWithString: "Smoothing"), strength], in: .leading)
        penGroup.isHidden = true
        redact.selectedSegment = 0
        redact.target = self
        redact.action = #selector(redactChanged)
        redact.isHidden = true

        let copy = NSButton(title: "Copy", target: self, action: #selector(copyClicked))
        copy.toolTip = "Copy the image with annotations (Cmd+C)"
        undoButton.target = self; undoButton.action = #selector(undoClicked)
        redoButton.target = self; redoButton.action = #selector(redoClicked)
        let clear = Self.iconButton("trash", "Remove all annotations")
        clear.target = self; clear.action = #selector(clearClicked)
        let history = NSStackView(views: [undoButton, redoButton, clear])
        history.spacing = 4

        let zoomOut = Self.iconButton("minus.magnifyingglass", "Zoom out (Cmd+-)")
        zoomOut.target = self; zoomOut.action = #selector(zoomOutClicked)
        let zoomIn = Self.iconButton("plus.magnifyingglass", "Zoom in (Cmd+=)")
        zoomIn.target = self; zoomIn.action = #selector(zoomInClicked)
        zoomLabel.bezelStyle = .inline
        zoomLabel.toolTip = "Actual size (Cmd+0)"
        zoomLabel.target = self; zoomLabel.action = #selector(actualClicked)
        zoomLabel.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let fit = NSButton(title: "Fit", target: self, action: #selector(fitClicked))
        fit.bezelStyle = .inline
        fit.toolTip = "Zoom to fit (Cmd+9)"
        let zoom = NSStackView(views: [zoomOut, zoomLabel, zoomIn, fit])
        zoom.spacing = 4
        setHistory(canUndo: false, canRedo: false)

        let colors = NSStackView(views: swatches)
        colors.spacing = 6
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        // Tool options come last on the left, so showing or hiding them moves nothing else.
        let row = NSStackView(views: [tools, colors, sizes, history, penGroup, redact, spacer, zoom, copy])
        row.spacing = 16
        row.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        highlightSwatch(0)
    }

    required init?(coder: NSCoder) { nil }

    private static func iconButton(_ symbol: String, _ tip: String) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: nil, action: nil)
        b.bezelStyle = .texturedRounded
        b.toolTip = tip
        return b
    }

    func setHistory(canUndo: Bool, canRedo: Bool) {
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = canRedo
    }

    func setZoom(_ magnification: CGFloat) { zoomLabel.title = "\(Int((magnification * 100).rounded()))%" }

    func selectTool(_ t: Tool) {
        tools.selectedSegment = Self.toolList.firstIndex { $0.0 == t } ?? 0
        penGroup.isHidden = t != .pen
        redact.isHidden = t != .pixelate
    }

    /// Reflects the selected shape's style.
    func show(color: RGBA, size: SizeLevel) {
        highlightSwatch(RGBA.palette.firstIndex(of: color) ?? -1)
        sizes.selectedSegment = SizeLevel.allCases.firstIndex(of: size) ?? 1
    }

    private func highlightSwatch(_ index: Int) {
        for (i, b) in swatches.enumerated() {
            b.layer?.borderWidth = i == index ? 3 : 1
            b.layer?.borderColor = (i == index ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        }
    }

    @objc private func toolChanged() {
        let t = Self.toolList[tools.selectedSegment].0
        penGroup.isHidden = t != .pen
        redact.isHidden = t != .pixelate
        onTool?(t)
    }

    @objc private func colorClicked(_ sender: NSButton) {
        highlightSwatch(sender.tag)
        onColor?(RGBA.palette[sender.tag])
    }

    @objc private func sizeChanged() { onSize?(SizeLevel.allCases[sizes.selectedSegment]) }
    @objc private func penStyleChanged() { onPenStyle?(PenStyle.allCases[penStyle.indexOfSelectedItem]) }
    @objc private func strengthChanged() { onPenStrength?(strength.doubleValue) }
    @objc private func copyClicked() { onCopy?() }
    @objc private func redactChanged() { onRedactMode?(RedactMode.allCases[redact.selectedSegment]) }
    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func clearClicked() { onClear?() }
    @objc private func zoomInClicked() { onZoom?(.zoomIn) }
    @objc private func zoomOutClicked() { onZoom?(.zoomOut) }
    @objc private func fitClicked() { onZoom?(.fit) }
    @objc private func actualClicked() { onZoom?(.actual) }
}
