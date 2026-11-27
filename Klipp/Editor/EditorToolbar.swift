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
    var onCopy: (() -> Void)?

    private let tools = NSSegmentedControl()
    private let sizes = NSSegmentedControl(labels: ["S", "M", "L"], trackingMode: .selectOne, target: nil, action: nil)
    private let penStyle = NSPopUpButton()
    private let strength = NSSlider(value: PenStyle.defaultStrength, minValue: 0, maxValue: 1, target: nil, action: nil)
    private var swatches: [NSButton] = []
    private let penGroup = NSStackView()

    private static let toolList: [(Tool, String, String)] = [
        (.arrow, "arrow.up.right", "Arrow (A)"), (.pen, "pencil.tip", "Pen (P)"),
        (.rectangle, "rectangle", "Rectangle (R)"), (.text, "textformat", "Text (T)"),
        (.pixelate, "square.grid.3x3.fill", "Pixelate (B)"),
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
        tools.selectedSegment = 0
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

        let copy = NSButton(title: "Copy", target: self, action: #selector(copyClicked))
        copy.toolTip = "Copy the image with annotations (Cmd+C)"

        let colors = NSStackView(views: swatches)
        colors.spacing = 6
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [tools, colors, sizes, penGroup, spacer, copy])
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

    func selectTool(_ t: Tool) {
        tools.selectedSegment = Self.toolList.firstIndex { $0.0 == t } ?? 0
        penGroup.isHidden = t != .pen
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
}
