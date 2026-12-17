import AppKit
import KlippCore

/// Two rows. The first: tools, colour, size, history, copy, and a » menu holding whatever a narrow
/// window cannot fit. The second, always shown so the canvas never moves: the options of the current
/// tool (or of the selected shape) and a hint about its modifier keys.
@MainActor
final class EditorToolbar: NSView, NSStackViewDelegate {
    var onTool: ((Tool) -> Void)?
    var onColor: ((RGBA) -> Void)?
    var onSize: ((SizeLevel) -> Void)?
    var onPenStyle: ((PenStyle) -> Void)?
    var onPenStrength: ((Double) -> Void)?
    var onRedactMode: ((RedactMode) -> Void)?
    var onArrowStyle: ((ArrowStyle) -> Void)?
    /// A gap picked for the open stitched screenshot.
    var onStitchGap: ((Int) -> Void)?
    private let stitchGap = NSSegmentedControl(labels: Stitch.gaps.map { $0 == 0 ? "None" : "\($0) px" },
                                               trackingMode: .selectOne, target: nil, action: nil)
    private let stitchGroup = NSStackView()
    private let arrowStyle = NSSegmentedControl()
    private static let arrowStyles: [(ArrowStyle, String)] = [(.classic, "Classic"), (.ink, "Ink: drawn by hand"), (.open, "Open head")]
    private let redact = NSSegmentedControl(labels: ["Pixelate", "Solid"], trackingMode: .selectOne, target: nil, action: nil)
    var onCopy: (() -> Void)?
    var onCopyText: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onPin: (() -> Void)?
    /// Expand: show more of the screen around the latest capture.
    var onExpand: (() -> Void)?
    /// A one-segment control, so it looks and lights up like the tools beside it.
    private let expandButton = NSSegmentedControl()
    private var expanding = false

    private let undoButton = EditorToolbar.iconButton("arrow.uturn.backward", "Undo (Cmd+Z)")
    private let redoButton = EditorToolbar.iconButton("arrow.uturn.forward", "Redo (Shift+Cmd+Z)")
    private let copyTextButton = EditorToolbar.iconButton("text.viewfinder", "Copy Text (Shift+Cmd+C)")
    private let pinButton = EditorToolbar.iconButton("pin", "Pin on Top (Shift+Cmd+P)")
    private let overflowButton = EditorToolbar.iconButton("chevron.right.2", "More")
    private let row = NSStackView()

    private let tools = NSSegmentedControl()
    private let sizes = NSSegmentedControl(labels: ["S", "M", "L"], trackingMode: .selectOne, target: nil, action: nil)
    private let penStyle = NSSegmentedControl(labels: ["Smooth", "Ink", "Even"], trackingMode: .selectOne, target: nil, action: nil)
    private let strength = NSSlider(value: EditorToolbar.savedPenStrength, minValue: 0, maxValue: 1, target: nil, action: nil)
    /// The current colour; a click opens the palette.
    private var colorButton = NSButton()
    private var currentColor = RGBA.palette[0]
    private static let customTag = 100
    private static let gridTag = 1000
    private static let customColorKey = "customColor"
    private var customColor: RGBA? = UserDefaults.standard.string(forKey: EditorToolbar.customColorKey).flatMap(RGBA.init(hex:))
    private var popover: NSPopover?
    private let penGroup = NSStackView()
    private let hint = NSTextField(labelWithString: "")
    private var tool: Tool = .arrow
    private var selection: Annotation?

    /// Tool, symbol, name with its key (tooltip and VoiceOver), and the row-2 hint.
    private static let toolList: [(Tool, String, String, String)] = [
        (.select, "cursorarrow", "Select (V)", "Drag to select several · Shift-click adds · Option-drag copies · Arrow keys move, Shift by 10"),
        (.arrow, "arrow.up.right", "Arrow (A)", "Shift: 15° steps · Drag the middle handle to bend"),
        (.pen, "scribble.variable", "Pen (P)", "Hold still to straighten · Shift: 15° steps"),
        (.marker, "highlighter", "Marker (H)", "Translucent highlight · Hold still to straighten · Shift: 15° steps"),
        (.rectangle, "rectangle", "Rectangle (R)", "Shift: square · Option: from the centre"),
        (.text, "textformat", "Text (T)", "Return or Esc finishes · Shift-Return: new line · Double-click edits"),
        (.counter, "1.circle", "Numbered Step (N)", "Click to place 1, 2, 3"),
        (.pixelate, "checkerboard.rectangle", "Hide (B)", "Shift: square · Option: from the centre"),
        (.spotlight, "flashlight.on.fill", "Spotlight (S)", "Dims everything outside the area · Shift: square"),
        (.eyedropper, "eyedropper", "Eyedropper (I)", "Click to pick a colour; its HEX goes to the clipboard"),
        (.crop, "crop", "Crop (C)", "Return applies · Esc cancels · Click outside to remove the crop"),
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        tools.segmentCount = Self.toolList.count
        tools.trackingMode = .selectOne
        // One size and weight for every glyph, so no tool looks heavier than the others.
        let glyph = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        for (i, t) in Self.toolList.enumerated() {
            let name = String(t.2.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces)
            tools.setImage(NSImage(systemSymbolName: t.1, accessibilityDescription: name)?.withSymbolConfiguration(glyph), forSegment: i)
            tools.setToolTip(t.2, forSegment: i)
            tools.setWidth(34, forSegment: i)
        }
        tools.selectedSegment = 1
        tools.target = self
        tools.action = #selector(toolChanged)
        expandButton.segmentCount = 1
        expandButton.trackingMode = .selectAny
        let expandTip = "Expand: pick more or less of the screen the screenshot was taken from"
        expandButton.setImage(NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right",
                                      accessibilityDescription: "Expand")?.withSymbolConfiguration(glyph), forSegment: 0)
        expandButton.setToolTip(expandTip, forSegment: 0)
        expandButton.setWidth(34, forSegment: 0)

        colorButton = Self.swatch(currentColor, tag: 0, target: self, action: #selector(colorButtonClicked(_:)))
        Self.setSelected(colorButton, true)
        // The chevron says the swatch opens a palette; it opens the same one.
        let chevron = NSButton(image: NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))!, target: self, action: #selector(colorChevronClicked))
        chevron.isBordered = false
        chevron.contentTintColor = .secondaryLabelColor
        chevron.setAccessibilityElement(false)
        let colorGroup = NSStackView(views: [colorButton, chevron])
        colorGroup.spacing = 3
        setCurrent(currentColor)

        sizes.selectedSegment = 1
        sizes.target = self
        sizes.action = #selector(sizeChanged)
        sizes.toolTip = "Line width and text size"

        penStyle.selectedSegment = PenStyle.allCases.firstIndex(of: Self.savedPenStyle) ?? 0
        penStyle.toolTip = "Pen style for new strokes"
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
        for (i, a) in Self.arrowStyles.enumerated() {
            arrowStyle.setImage(Self.arrowPreview(a.0, name: a.1), forSegment: i)
            arrowStyle.setToolTip(a.1, forSegment: i)
            arrowStyle.setWidth(36, forSegment: i)
        }
        arrowStyle.selectedSegment = Self.arrowStyles.firstIndex { $0.0 == Self.savedArrowStyle } ?? 0
        arrowStyle.target = self
        arrowStyle.action = #selector(arrowStyleChanged)
        redact.selectedSegment = RedactMode.allCases.firstIndex(of: Self.savedRedactMode) ?? 0
        redact.target = self
        redact.action = #selector(redactChanged)
        redact.isHidden = true
        stitchGap.target = self
        stitchGap.action = #selector(stitchGapChanged)
        stitchGap.toolTip = "Space between the stitched screenshots"
        let gapLabel = NSTextField(labelWithString: "Gap")
        gapLabel.font = .systemFont(ofSize: 11)
        gapLabel.textColor = .secondaryLabelColor
        stitchGroup.setViews([gapLabel, stitchGap], in: .leading)
        stitchGroup.spacing = 6
        stitchGroup.isHidden = true

        copyTextButton.target = self; copyTextButton.action = #selector(copyTextClicked)
        pinButton.target = self; pinButton.action = #selector(pinClicked)
        expandButton.target = self; expandButton.action = #selector(expandClicked)
        expandButton.isHidden = true
        let copy = NSButton(title: "Copy", target: self, action: #selector(copyClicked))
        // The main action: the only accent-coloured control in the bar.
        copy.bezelColor = .controlAccentColor
        copy.toolTip = "Copy the image with annotations (Cmd+C)"
        undoButton.target = self; undoButton.action = #selector(undoClicked)
        redoButton.target = self; redoButton.action = #selector(redoClicked)
        overflowButton.target = self; overflowButton.action = #selector(overflowClicked(_:))
        overflowButton.isHidden = true
        setHistory(canUndo: false, canRedo: false)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let sizesDivider = Self.divider(), historyDivider = Self.divider()
        // Buttons sit directly in the row, so a narrow window detaches them one at a time, keeping
        // whatever still fits; the detached ones are listed under ».
        row.setViews([tools, expandButton, Self.divider(), colorGroup, sizesDivider, sizes, historyDivider,
                      undoButton, redoButton, spacer, pinButton, copyTextButton, copy, overflowButton], in: .leading)
        row.spacing = 12
        for v in [undoButton, redoButton, pinButton] { row.setCustomSpacing(4, after: v) }
        row.setCustomSpacing(8, after: copyTextButton)
        row.setCustomSpacing(6, after: tools)
        row.setCustomSpacing(4, after: copy)
        // What goes first: copy text, pin, redo, undo, then the sizes; tools, colour, Copy and » always stay.
        row.setClippingResistancePriority(.defaultLow, for: .horizontal)
        for (views, priority) in [([copyTextButton], 450), ([pinButton], 460), ([redoButton], 480),
                                  ([historyDivider, undoButton], 490), ([sizesDivider, sizes], 600)] as [([NSView], Float)] {
            views.forEach { row.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: priority), for: $0) }
        }
        row.delegate = self
        row.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 4, right: 12)

        // At most one option group shows; the row keeps its height when none does, and the hint
        // fills the rest, truncated first when the window is narrow.
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        hint.setContentHuggingPriority(.init(1), for: .horizontal)
        let options = NSStackView(views: [penGroup, redact, arrowStyle, hint, stitchGroup])
        options.spacing = 12
        options.edgeInsets = NSEdgeInsets(top: 2, left: 12, bottom: 6, right: 12)
        options.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let rows = NSStackView(views: [row, options])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: leadingAnchor), rows.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.topAnchor.constraint(equalTo: topAnchor), rows.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.widthAnchor.constraint(equalTo: rows.widthAnchor),
            options.widthAnchor.constraint(equalTo: rows.widthAnchor),
        ])
        tool = Self.toolList[tools.selectedSegment].0
        showOptions()
    }

    /// The arrow style drawn by the canvas's own renderer, so the segment shows what you get.
    private static func arrowPreview(_ style: ArrowStyle, name: String) -> NSImage {
        let image = NSImage(size: CGSize(width: 22, height: 16), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            var a = Annotation(kind: .arrow(from: CGPoint(x: 3, y: 3), to: CGPoint(x: rect.maxX - 3, y: rect.maxY - 3)),
                               color: RGBA(0, 0, 0), size: .small)
            a.arrowStyle = style
            AnnotationRenderer(scale: 0.6).draw(a, original: blankImage, in: ctx)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = name
        return image
    }

    private static let blankImage = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!.makeImage()!

    // The delegate calls come in the middle of the row's layout; » changes the row, so it waits.
    func stackView(_ stackView: NSStackView, willDetach views: [NSView]) {
        DispatchQueue.main.async { [weak self] in self?.updateOverflow() }
    }

    func stackView(_ stackView: NSStackView, didReattach views: [NSView]) {
        DispatchQueue.main.async { [weak self] in self?.updateOverflow() }
    }

    /// The row also detaches hidden views (» itself, Expand when not offered); only views it had no
    /// room for go under ». Counting the hidden ones showed » and hid it again, over and over.
    private func updateOverflow() {
        overflowButton.isHidden = !row.detachedViews.contains { ($0 is NSButton || $0 is NSSegmentedControl) && !$0.isHidden }
    }

    /// Lists what the row detached, in row order, with the same shortcuts as the buttons.
    @objc private func overflowClicked(_ sender: NSButton) {
        let detached = row.detachedViews
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
                 on: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) {
            let box = MenuAction(action)
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = box
            item.representedObject = box
            item.state = on ? .on : .off
            item.isEnabled = enabled
            menu.addItem(item)
        }
        if detached.contains(sizes) {
            menu.addItem(.sectionHeader(title: "Size"))
            for (i, level) in ["Small", "Medium", "Large"].enumerated() {
                add(level, on: sizes.selectedSegment == i) { [weak self] in
                    self?.sizes.selectedSegment = i
                    self?.sizeChanged()
                }
            }
            menu.addItem(.separator())
        }
        if detached.contains(undoButton) { add("Undo", "z", enabled: undoButton.isEnabled) { [weak self] in self?.onUndo?() } }
        if detached.contains(redoButton) {
            add("Redo", "z", [.command, .shift], enabled: redoButton.isEnabled) { [weak self] in self?.onRedo?() }
        }
        if detached.contains(pinButton) {
            add("Pin on Top", "p", [.command, .shift]) { [weak self] in self?.onPin?() }
        }
        if detached.contains(copyTextButton) {
            add("Copy Text", "c", [.command, .shift]) { [weak self] in self?.onCopyText?() }
        }
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    required init?(coder: NSCoder) { nil }

    /// Borderless and grey like the tool glyphs; the bezel shows only under the pointer.
    static func iconButton(_ symbol: String, _ tip: String) -> NSButton {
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

    static func styleTextButton(_ b: NSButton) {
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

    func selectTool(_ t: Tool) {
        tools.selectedSegment = Self.toolList.firstIndex { $0.0 == t } ?? 0
        tool = t
        showOptions()
    }

    /// The selected shape, or nil; with the select tool its options show in row 2.
    func show(selection a: Annotation?) {
        selection = a
        showOptions()
    }

    private func showOptions() {
        let shown = tool == .select ? selection : nil
        let isArrow: Bool = if case .arrow? = shown?.kind { true } else { false }
        penGroup.isHidden = expanding || tool != .pen
        redact.isHidden = expanding || !(tool == .pixelate || shown?.redactMode != nil)
        arrowStyle.isHidden = expanding || !(tool == .arrow || isArrow)
        hint.stringValue = expanding ? "Drag the edges or the frame to pick any part of the screen · Return applies · Esc cancels"
            : Self.toolList.first { $0.0 == tool }?.3 ?? ""
    }

    /// Expand shows only for the latest capture, whose screen frame is kept; lit while expanding.
    func showExpand(available: Bool, active: Bool) {
        expandButton.isHidden = !available
        expanding = active
        expandButton.setSelected(active, forSegment: 0)
        showOptions()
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
        if RGBA.palette.contains(color) { setCurrent(color) } else { setCustom(color) }
        sizes.selectedSegment = SizeLevel.allCases.firstIndex(of: size) ?? 1
    }

    private func setCurrent(_ c: RGBA) {
        currentColor = c
        colorButton.layer?.sublayers?.first?.backgroundColor = c.cgColor
        colorButton.toolTip = "Colour: \(Self.colorName(c)) \(c.hex)"
        colorButton.setAccessibilityLabel("Colour")
        colorButton.setAccessibilityValue(Self.colorName(c))
    }

    /// A selected swatch gets a ring with a gap, so its own colour stays fully visible (an accent
    /// border hid the colour and vanished on the blue swatch).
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

    /// Remembers `c` as the custom swatch in the palette and makes it current (eyedropper, the
    /// big grid, a selected shape with such a colour).
    func setCustom(_ c: RGBA) {
        customColor = c
        UserDefaults.standard.set(c.hex, forKey: Self.customColorKey)
        setCurrent(c)
    }

    /// The presets and the custom colour on top, the big grid under them, the system panel last.
    /// Names for the preset and grid colours, for tooltips and VoiceOver; others show their HEX.
    private static let colorNames: [String: String] = [
        "#FF3B30": "Red", "#FF9500": "Orange", "#FFCC00": "Yellow", "#34C759": "Green", "#00C7BE": "Teal",
        "#007AFF": "Blue", "#AF52DE": "Purple", "#FF2D55": "Pink", "#B3261E": "Dark Red", "#A2845E": "Brown",
        "#8E8E00": "Olive", "#1E7B34": "Dark Green", "#00727A": "Dark Teal", "#1C3FAA": "Navy",
        "#5E2B97": "Dark Purple", "#C2185B": "Raspberry", "#FFF59D": "Light Yellow", "#C8E6C9": "Light Green",
        "#BBDEFB": "Light Blue", "#F8BBD0": "Light Pink", "#FFFFFF": "White", "#C7C7CC": "Light Grey",
        "#8E8E93": "Grey", "#3A3A3C": "Dark Grey", "#000000": "Black",
    ]

    static func colorName(_ c: RGBA) -> String { colorNames[c.hex] ?? c.hex }

    @objc private func colorChevronClicked() { colorButtonClicked(colorButton) }

    @objc private func colorButtonClicked(_ sender: NSButton) {
        func swatch(_ c: RGBA, _ tag: Int) -> NSButton {
            let b = Self.swatch(c, tag: tag, target: self, action: #selector(paletteClicked(_:)))
            b.toolTip = Self.colorNames[c.hex].map { "\($0) \(c.hex)" } ?? c.hex
            b.setAccessibilityLabel(Self.colorName(c))
            return b
        }
        var presets = RGBA.palette.enumerated().map { swatch($1, $0) }
        if let customColor { presets.append(swatch(customColor, Self.customTag)) }
        if let current = presets.first(where: { color(forTag: $0.tag) == currentColor }) { Self.setSelected(current, true) }
        let top = NSStackView(views: presets)
        top.spacing = 10
        let grid = NSGridView()
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        let all = RGBA.extendedPalette
        var rows = [presets]
        for row in stride(from: 0, to: all.count, by: 8) {
            let line = all[row..<min(row + 8, all.count)].enumerated().map { i, c in swatch(c, Self.gridTag + row + i) }
            rows.append(line)
            grid.addRow(with: line)
        }
        let other = NSButton(title: "Other Colour…", target: self, action: #selector(otherColorClicked))
        other.bezelStyle = .inline
        let line = NSBox()
        line.boxType = .separator
        let stack = NSStackView(views: [top, line, grid, other])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        // The popover takes its size from the view; the padding is set by constraints so it counts.
        let container = PaletteKeyboardView(rows: rows,
                                            start: presets.firstIndex { color(forTag: $0.tag) == currentColor } ?? 0)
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
        container.window?.makeFirstResponder(container)
        popover = pop
    }

    private func color(forTag tag: Int) -> RGBA? {
        switch tag {
        case Self.customTag: customColor
        case Self.gridTag...: RGBA.extendedPalette[tag - Self.gridTag]
        default: RGBA.palette[tag]
        }
    }

    @objc private func paletteClicked(_ sender: NSButton) {
        guard let c = color(forTag: sender.tag) else { return }
        popover?.close()
        if sender.tag >= Self.gridTag { setCustom(c) } else { setCurrent(c) }
        onColor?(c)
    }

    @objc private func otherColorClicked() {
        popover?.close()
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.isContinuous = false
        panel.color = NSColor(cgColor: currentColor.cgColor) ?? .white
        panel.orderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        guard let c = sender.color.usingColorSpace(.sRGB) else { return }
        let rgba = RGBA(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        setCustom(rgba)
        onColor?(rgba)
    }

    @objc private func toolChanged() {
        tool = Self.toolList[tools.selectedSegment].0
        showOptions()
        onTool?(tool)
    }

    /// Shows the gap picker for a stitched screenshot with its current gap; nil hides it.
    func show(stitchGap gap: Int?) {
        stitchGroup.isHidden = gap == nil
        if let gap { stitchGap.selectedSegment = Stitch.gaps.firstIndex(of: gap) ?? -1 }
    }
    @objc private func stitchGapChanged() {
        guard Stitch.gaps.indices.contains(stitchGap.selectedSegment) else { return }
        onStitchGap?(Stitch.gaps[stitchGap.selectedSegment])
    }
    @objc private func sizeChanged() { onSize?(SizeLevel.allCases[sizes.selectedSegment]) }
    @objc private func penStyleChanged() {
        let style = PenStyle.allCases[penStyle.selectedSegment]
        Self.savedPenStyle = style
        onPenStyle?(style)
    }
    @objc private func strengthChanged() {
        Self.savedPenStrength = strength.doubleValue
        onPenStrength?(strength.doubleValue)
    }
    @objc private func copyClicked() { onCopy?() }
    @objc private func copyTextClicked() { onCopyText?() }
    /// The click toggled the segment by itself; it lights up only once Expand mode really starts.
    @objc private func expandClicked() {
        expandButton.setSelected(expanding, forSegment: 0)
        onExpand?()
    }
    @objc private func pinClicked() { onPin?() }
    @objc private func redactChanged() {
        let mode = RedactMode.allCases[redact.selectedSegment]
        Self.savedRedactMode = mode
        onRedactMode?(mode)
    }
    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
}

/// The palette's keyboard: arrow keys move a focus ring over the swatches, Return or Space picks
/// the focused one, Esc closes the popover (NSPopover's own).
@MainActor
private final class PaletteKeyboardView: NSView {
    private let rows: [[NSButton]]
    private var row = 0, column: Int
    private var showsFocus = false

    init(rows: [[NSButton]], start: Int) {
        self.rows = rows
        column = start
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: column -= 1
        case 124: column += 1
        case 125: row = min(row + 1, rows.count - 1)
        case 126: row = max(row - 1, 0)
        case 36, 76, 49:
            if showsFocus { rows[row][min(column, rows[row].count - 1)].performClick(nil) }
            return
        default: super.keyDown(with: event); return
        }
        column = min(max(column, 0), rows[row].count - 1)
        showsFocus = true
        for (r, line) in rows.enumerated() {
            for (c, b) in line.enumerated() {
                guard let ring = b.layer else { continue }
                // The current colour keeps its own ring (its fill is inset) when the focus moves on.
                let isCurrent = (ring.sublayers?.first?.frame.width ?? 0) < ring.bounds.width
                let focused = r == row && c == column
                ring.borderColor = (focused ? NSColor.controlAccentColor : NSColor.labelColor).cgColor
                ring.borderWidth = focused || isCurrent ? 2 : 0
            }
        }
    }
}
