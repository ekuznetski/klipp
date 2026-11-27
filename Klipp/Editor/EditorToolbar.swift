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
    var onCopyText: (() -> Void)?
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
    private var customSwatch = NSButton()
    private let moreColors = NSButton(image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More colours")!,
                                      target: nil, action: nil)
    private static let customTag = 100
    private static let customColorKey = "customColor"
    private var customColor: RGBA? = UserDefaults.standard.string(forKey: EditorToolbar.customColorKey).flatMap(RGBA.init(hex:))
    private var popover: NSPopover?
    private let penGroup = NSStackView()

    private static let toolList: [(Tool, String, String)] = [
        (.select, "cursorarrow", "Select, drag to select several (V)"),
        (.arrow, "arrow.up.right", "Arrow (A)"), (.pen, "pencil.tip", "Pen (P)"),
        (.marker, "highlighter", "Marker: translucent highlight, Shift for a straight one (H)"),
        (.rectangle, "rectangle", "Rectangle (R)"), (.text, "textformat", "Text (T)"),
        (.counter, "1.circle", "Numbered step: click to place 1, 2, 3 (N)"),
        (.pixelate, "checkerboard.rectangle", "Hide: pixelate or solid fill (B)"),
        (.spotlight, "flashlight.on.fill", "Spotlight: dim everything outside the area (S)"),
        (.eyedropper, "eyedropper", "Pick a colour from the screenshot and copy its HEX (I)"),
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
            swatches.append(Self.swatch(c, tag: i, target: self, action: #selector(colorClicked(_:))))
        }
        // The eighth swatch holds the last colour picked with the eyedropper or chosen under "more".
        customSwatch = Self.swatch(customColor ?? .init(1, 1, 1), tag: Self.customTag, target: self, action: #selector(colorClicked(_:)))
        customSwatch.isHidden = customColor == nil
        customSwatch.toolTip = customColor?.hex
        swatches.append(customSwatch)
        moreColors.target = self
        moreColors.action = #selector(moreColorsClicked(_:))
        moreColors.isBordered = false
        moreColors.toolTip = "More colours"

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

        let copyText = Self.iconButton("text.viewfinder", "Copy the text in the screenshot (Shift+Cmd+C)")
        copyText.target = self; copyText.action = #selector(copyTextClicked)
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

        let colors = NSStackView(views: swatches + [moreColors])
        colors.spacing = 6
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        // Tool options come last on the left, so showing or hiding them moves nothing else.
        let row = NSStackView(views: [tools, colors, sizes, history, penGroup, redact, spacer, zoom, copyText, copy])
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
        if let i = RGBA.palette.firstIndex(of: color) { highlightSwatch(i) } else { setCustom(color) }
        sizes.selectedSegment = SizeLevel.allCases.firstIndex(of: size) ?? 1
    }

    private func highlightSwatch(_ tag: Int) {
        for b in swatches {
            b.layer?.borderWidth = b.tag == tag ? 3 : 1
            b.layer?.borderColor = (b.tag == tag ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        }
    }

    private static func swatch(_ c: RGBA, tag: Int, target: AnyObject, action: Selector) -> NSButton {
        let b = NSButton(title: "", target: target, action: action)
        b.tag = tag
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.backgroundColor = c.cgColor
        b.layer?.cornerRadius = 9
        b.layer?.borderColor = NSColor.separatorColor.cgColor
        b.layer?.borderWidth = 1
        b.widthAnchor.constraint(equalToConstant: 18).isActive = true
        b.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return b
    }

    /// Puts `c` into the eighth swatch, remembers it and selects it (eyedropper, "more" grid,
    /// a selected shape with such a colour).
    func setCustom(_ c: RGBA) {
        customColor = c
        UserDefaults.standard.set(c.hex, forKey: Self.customColorKey)
        customSwatch.layer?.backgroundColor = c.cgColor
        customSwatch.toolTip = c.hex
        customSwatch.isHidden = false
        highlightSwatch(Self.customTag)
    }

    @objc private func moreColorsClicked(_ sender: NSButton) {
        let grid = NSGridView()
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        let all = RGBA.extendedPalette
        for row in stride(from: 0, to: all.count, by: 8) {
            grid.addRow(with: all[row..<min(row + 8, all.count)].enumerated().map { i, c in
                Self.swatch(c, tag: 1000 + row + i, target: self, action: #selector(gridColorClicked(_:)))
            })
        }
        let other = NSButton(title: "Other Colour…", target: self, action: #selector(otherColorClicked))
        other.bezelStyle = .inline
        let stack = NSStackView(views: [grid, other])
        stack.orientation = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        // The popover takes its size from the view; the padding is set by constraints so it counts.
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
        ])
        let vc = NSViewController()
        vc.view = container
        vc.preferredContentSize = container.fittingSize
        let pop = NSPopover()
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        popover = pop
    }

    @objc private func gridColorClicked(_ sender: NSButton) {
        let c = RGBA.extendedPalette[sender.tag - 1000]
        popover?.close()
        setCustom(c)
        onColor?(c)
    }

    @objc private func otherColorClicked() {
        popover?.close()
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.isContinuous = false
        if let c = customColor { panel.color = NSColor(cgColor: c.cgColor) ?? .white }
        panel.orderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        guard let c = sender.color.usingColorSpace(.sRGB) else { return }
        let rgba = RGBA(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        setCustom(rgba)
        onColor?(rgba)
    }

    @objc private func toolChanged() {
        let t = Self.toolList[tools.selectedSegment].0
        penGroup.isHidden = t != .pen
        redact.isHidden = t != .pixelate
        onTool?(t)
    }

    @objc private func colorClicked(_ sender: NSButton) {
        highlightSwatch(sender.tag)
        if sender.tag == Self.customTag { if let c = customColor { onColor?(c) } } else { onColor?(RGBA.palette[sender.tag]) }
    }

    @objc private func sizeChanged() { onSize?(SizeLevel.allCases[sizes.selectedSegment]) }
    @objc private func penStyleChanged() { onPenStyle?(PenStyle.allCases[penStyle.indexOfSelectedItem]) }
    @objc private func strengthChanged() { onPenStrength?(strength.doubleValue) }
    @objc private func copyClicked() { onCopy?() }
    @objc private func copyTextClicked() { onCopyText?() }
    @objc private func redactChanged() { onRedactMode?(RedactMode.allCases[redact.selectedSegment]) }
    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func clearClicked() { onClear?() }
    @objc private func zoomInClicked() { onZoom?(.zoomIn) }
    @objc private func zoomOutClicked() { onZoom?(.zoomOut) }
    @objc private func fitClicked() { onZoom?(.fit) }
    @objc private func actualClicked() { onZoom?(.actual) }
}
