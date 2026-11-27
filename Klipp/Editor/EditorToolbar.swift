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
    var onArrowStyle: ((ArrowStyle) -> Void)?
    /// Shown while the arrow tool is on, like the pen's options.
    private let arrowStyle = NSSegmentedControl()
    private static let arrowStyles: [(ArrowStyle, String, String)] = [
        (.classic, "arrow.up.right", "Classic arrow"), (.ink, "scribble", "Ink: drawn by hand"),
        (.open, "chevron.right", "Open head")]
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
    private let strength = NSSlider(value: EditorToolbar.savedPenStrength, minValue: 0, maxValue: 1, target: nil, action: nil)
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
        // One size and weight for every glyph, so no tool looks heavier than the others.
        let glyph = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        for (i, t) in Self.toolList.enumerated() {
            tools.setImage(NSImage(systemSymbolName: t.1, accessibilityDescription: t.2)?.withSymbolConfiguration(glyph), forSegment: i)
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
        moreColors.image = moreColors.image?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        moreColors.contentTintColor = .secondaryLabelColor
        moreColors.widthAnchor.constraint(equalToConstant: 20).isActive = true
        moreColors.heightAnchor.constraint(equalToConstant: 20).isActive = true

        sizes.selectedSegment = 1
        sizes.target = self
        sizes.action = #selector(sizeChanged)
        sizes.toolTip = "Line width and text size"

        penStyle.addItems(withTitles: ["Smooth", "Ink", "Even"])
        penStyle.selectItem(at: PenStyle.allCases.firstIndex(of: Self.savedPenStyle) ?? 0)
        penStyle.target = self
        penStyle.action = #selector(penStyleChanged)
        strength.target = self
        strength.action = #selector(strengthChanged)
        strength.widthAnchor.constraint(equalToConstant: 90).isActive = true
        strength.toolTip = "Smoothing strength"
        let smoothing = NSTextField(labelWithString: "Smoothing")
        smoothing.font = .systemFont(ofSize: 11)
        smoothing.textColor = .secondaryLabelColor
        penGroup.setViews([penStyle, smoothing, strength], in: .leading)
        penGroup.isHidden = true
        arrowStyle.segmentCount = Self.arrowStyles.count
        arrowStyle.trackingMode = .selectOne
        let glyphSmall = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        for (i, a) in Self.arrowStyles.enumerated() {
            arrowStyle.setImage(NSImage(systemSymbolName: a.1, accessibilityDescription: a.2)?.withSymbolConfiguration(glyphSmall), forSegment: i)
            arrowStyle.setToolTip(a.2, forSegment: i)
            arrowStyle.setWidth(32, forSegment: i)
        }
        arrowStyle.selectedSegment = Self.arrowStyles.firstIndex { $0.0 == Self.savedArrowStyle } ?? 0
        arrowStyle.target = self
        arrowStyle.action = #selector(arrowStyleChanged)
        redact.selectedSegment = RedactMode.allCases.firstIndex(of: Self.savedRedactMode) ?? 0
        redact.target = self
        redact.action = #selector(redactChanged)
        redact.isHidden = true

        let copyText = Self.iconButton("text.viewfinder", "Copy the text in the screenshot (Shift+Cmd+C)")
        copyText.target = self; copyText.action = #selector(copyTextClicked)
        let copy = NSButton(title: "Copy", target: self, action: #selector(copyClicked))
        // The main action: the only accent-coloured control in the bar.
        copy.bezelColor = .controlAccentColor
        copy.toolTip = "Copy the image with annotations (Cmd+C)"
        undoButton.target = self; undoButton.action = #selector(undoClicked)
        redoButton.target = self; redoButton.action = #selector(redoClicked)
        let clear = Self.iconButton("trash", "Remove all annotations")
        clear.target = self; clear.action = #selector(clearClicked)

        let zoomOut = Self.iconButton("minus.magnifyingglass", "Zoom out (Cmd+-)")
        zoomOut.target = self; zoomOut.action = #selector(zoomOutClicked)
        let zoomIn = Self.iconButton("plus.magnifyingglass", "Zoom in (Cmd+=)")
        zoomIn.target = self; zoomIn.action = #selector(zoomInClicked)
        Self.styleTextButton(zoomLabel)
        zoomLabel.toolTip = "Actual size (Cmd+0)"
        zoomLabel.target = self; zoomLabel.action = #selector(actualClicked)
        zoomLabel.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let fit = NSButton(title: "Fit", target: self, action: #selector(fitClicked))
        Self.styleTextButton(fit)
        fit.toolTip = "Zoom to fit (Cmd+9)"
        setHistory(canUndo: false, canRedo: false)

        let colors = NSStackView(views: swatches + [moreColors])
        colors.spacing = 8
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        // Tool options come last on the left, so showing or hiding them moves nothing else.
        let sizesDivider = Self.divider(), historyDivider = Self.divider()
        // Buttons sit directly in the row, so a narrow window hides them one at a time, keeping
        // whatever still fits.
        let row = NSStackView(views: [tools, Self.divider(), colors, sizesDivider, sizes, historyDivider,
                                      undoButton, redoButton, clear, penGroup, redact, arrowStyle, spacer,
                                      zoomOut, zoomLabel, zoomIn, fit, copyText, copy])
        row.spacing = 12
        for v in [undoButton, redoButton, zoomOut, zoomLabel, zoomIn] { row.setCustomSpacing(4, after: v) }
        row.setCustomSpacing(8, after: copyText)
        // What goes first: buttons with keyboard shortcuts (zoom, copy text, clear, redo, undo),
        // then the tool's options and the sizes; tools, colours and Copy always stay.
        row.setClippingResistancePriority(.defaultLow, for: .horizontal)
        for (views, priority) in [([fit], 400), ([zoomIn], 405), ([zoomLabel], 410), ([zoomOut], 415), ([copyText], 450),
                                  ([clear], 470), ([redoButton], 480), ([historyDivider, undoButton], 490),
                                  ([penGroup, redact, arrowStyle], 520), ([sizesDivider, sizes], 600)] as [([NSView], Float)] {
            views.forEach { row.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: priority), for: $0) }
        }
        row.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        highlightSwatch(0)
        showOptions(for: Self.toolList[tools.selectedSegment].0)
    }

    required init?(coder: NSCoder) { nil }

    /// Borderless and grey like the tool glyphs; the bezel shows only under the pointer.
    private static func iconButton(_ symbol: String, _ tip: String) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: nil, action: nil)
        b.bezelStyle = .texturedRounded
        b.isBordered = false
        b.showsBorderOnlyWhileMouseInside = true
        b.contentTintColor = .secondaryLabelColor
        b.toolTip = tip
        b.widthAnchor.constraint(equalToConstant: 28).isActive = true
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    private static func styleTextButton(_ b: NSButton) {
        b.bezelStyle = .texturedRounded
        b.isBordered = false
        b.showsBorderOnlyWhileMouseInside = true
        b.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        b.contentTintColor = .labelColor
    }

    /// A thin vertical line between groups of controls.
    private static func divider() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 16).isActive = true
        return line
    }

    func setHistory(canUndo: Bool, canRedo: Bool) {
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = canRedo
    }

    func setZoom(_ magnification: CGFloat) { zoomLabel.title = "\(Int((magnification * 100).rounded()))%" }

    func selectTool(_ t: Tool) {
        tools.selectedSegment = Self.toolList.firstIndex { $0.0 == t } ?? 0
        showOptions(for: t)
    }

    private func showOptions(for t: Tool) {
        penGroup.isHidden = t != .pen
        redact.isHidden = t != .pixelate
        arrowStyle.isHidden = t != .arrow
    }

    /// The arrow style new arrows get, kept between launches.
    static var savedArrowStyle: ArrowStyle {
        get { UserDefaults.standard.string(forKey: "arrowStyle").flatMap(ArrowStyle.init(rawValue:)) ?? .classic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "arrowStyle") }
    }

    /// The pen style new strokes get, kept between launches.
    static var savedPenStyle: PenStyle {
        get { UserDefaults.standard.string(forKey: "penStyle").flatMap(PenStyle.init(rawValue:)) ?? .smooth }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "penStyle") }
    }

    /// The pen smoothing strength, kept between launches.
    static var savedPenStrength: Double {
        get { UserDefaults.standard.object(forKey: "penStrength") as? Double ?? PenStyle.defaultStrength }
        set { UserDefaults.standard.set(newValue, forKey: "penStrength") }
    }

    /// The hide mode new hide shapes get, kept between launches.
    static var savedRedactMode: RedactMode {
        get { UserDefaults.standard.string(forKey: "redactMode").flatMap(RedactMode.init(rawValue:)) ?? .pixelate }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "redactMode") }
    }

    /// Reflects a selected hide shape's mode.
    func show(redactMode mode: RedactMode) {
        redact.selectedSegment = RedactMode.allCases.firstIndex(of: mode) ?? 0
    }

    /// Reflects a selected arrow's style.
    func show(arrowStyle style: ArrowStyle) {
        arrowStyle.selectedSegment = Self.arrowStyles.firstIndex { $0.0 == style } ?? 0
    }

    @objc private func arrowStyleChanged() {
        let style = Self.arrowStyles[arrowStyle.selectedSegment].0
        Self.savedArrowStyle = style
        onArrowStyle?(style)
    }

    /// Reflects the selected shape's style.
    func show(color: RGBA, size: SizeLevel) {
        if let i = RGBA.palette.firstIndex(of: color) { highlightSwatch(i) } else { setCustom(color) }
        sizes.selectedSegment = SizeLevel.allCases.firstIndex(of: size) ?? 1
    }

    /// The selected swatch gets a ring with a gap, so its own colour stays fully visible (an accent
    /// border hid the colour and vanished on the blue swatch).
    private func highlightSwatch(_ tag: Int) {
        for b in swatches { Self.setSelected(b, b.tag == tag) }
    }

    private static func setSelected(_ b: NSButton, _ selected: Bool) {
        guard let ring = b.layer, let fill = ring.sublayers?.first else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.borderWidth = selected ? 2 : 0
        ring.borderColor = NSColor.labelColor.cgColor
        fill.frame = ring.bounds.insetBy(dx: selected ? 4 : 0, dy: selected ? 4 : 0)
        fill.cornerRadius = fill.frame.width / 2
        CATransaction.commit()
    }

    private static func swatch(_ c: RGBA, tag: Int, target: AnyObject, action: Selector) -> NSButton {
        let b = NSButton(title: "", target: target, action: action)
        b.tag = tag
        b.isBordered = false
        b.wantsLayer = true
        b.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        b.layer?.cornerRadius = 10
        // The colour sits on its own layer with a faint edge, so black and white swatches stay
        // visible on the dark bar.
        let fill = CALayer()
        fill.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        fill.cornerRadius = 10
        fill.backgroundColor = c.cgColor
        fill.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
        fill.borderWidth = 1
        b.layer?.addSublayer(fill)
        b.widthAnchor.constraint(equalToConstant: 20).isActive = true
        b.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return b
    }

    /// Puts `c` into the eighth swatch, remembers it and selects it (eyedropper, "more" grid,
    /// a selected shape with such a colour).
    func setCustom(_ c: RGBA) {
        customColor = c
        UserDefaults.standard.set(c.hex, forKey: Self.customColorKey)
        customSwatch.layer?.sublayers?.first?.backgroundColor = c.cgColor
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
        showOptions(for: t)
        onTool?(t)
    }

    @objc private func colorClicked(_ sender: NSButton) {
        highlightSwatch(sender.tag)
        if sender.tag == Self.customTag { if let c = customColor { onColor?(c) } } else { onColor?(RGBA.palette[sender.tag]) }
    }

    @objc private func sizeChanged() { onSize?(SizeLevel.allCases[sizes.selectedSegment]) }
    @objc private func penStyleChanged() {
        let style = PenStyle.allCases[penStyle.indexOfSelectedItem]
        Self.savedPenStyle = style
        onPenStyle?(style)
    }
    @objc private func strengthChanged() {
        Self.savedPenStrength = strength.doubleValue
        onPenStrength?(strength.doubleValue)
    }
    @objc private func copyClicked() { onCopy?() }
    @objc private func copyTextClicked() { onCopyText?() }
    @objc private func redactChanged() {
        let mode = RedactMode.allCases[redact.selectedSegment]
        Self.savedRedactMode = mode
        onRedactMode?(mode)
    }
    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func clearClicked() { onClear?() }
    @objc private func zoomInClicked() { onZoom?(.zoomIn) }
    @objc private func zoomOutClicked() { onZoom?(.zoomOut) }
    @objc private func fitClicked() { onZoom?(.fit) }
    @objc private func actualClicked() { onZoom?(.actual) }
}
