import AppKit

/// Zoom out, the zoom level (click for actual size), zoom in and Fit, floating over the canvas's
/// bottom-right corner so the toolbar keeps its width for the tools.
@MainActor
final class ZoomPill: NSView {
    enum Action { case zoomIn, zoomOut, fit, actual }
    var onZoom: ((Action) -> Void)?

    private let level = NSButton(title: "100%", target: nil, action: nil)

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.92).cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.1).cgColor

        let zoomOut = EditorToolbar.iconButton("minus.magnifyingglass", "Zoom out (Cmd+-)")
        zoomOut.target = self; zoomOut.action = #selector(zoomOutClicked)
        let zoomIn = EditorToolbar.iconButton("plus.magnifyingglass", "Zoom in (Cmd+=)")
        zoomIn.target = self; zoomIn.action = #selector(zoomInClicked)
        EditorToolbar.styleTextButton(level)
        level.toolTip = "Actual size (Cmd+0)"
        level.target = self; level.action = #selector(actualClicked)
        level.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let fit = NSButton(title: "Fit", target: self, action: #selector(fitClicked))
        EditorToolbar.styleTextButton(fit)
        fit.toolTip = "Zoom to fit (Cmd+9)"

        let row = NSStackView(views: [zoomOut, level, zoomIn, fit])
        row.spacing = 2
        row.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 6)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        // Faded while the pointer is elsewhere, so it hides less of the screenshot under it.
        alphaValue = Self.restingAlpha
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    private static let restingAlpha: CGFloat = 0.6

    override func mouseEntered(with event: NSEvent) { animator().alphaValue = 1 }
    override func mouseExited(with event: NSEvent) { animator().alphaValue = Self.restingAlpha }

    required init?(coder: NSCoder) { nil }

    func setZoom(_ magnification: CGFloat) { level.title = "\(Int((magnification * 100).rounded()))%" }

    @objc private func zoomInClicked() { onZoom?(.zoomIn) }
    @objc private func zoomOutClicked() { onZoom?(.zoomOut) }
    @objc private func fitClicked() { onZoom?(.fit) }
    @objc private func actualClicked() { onZoom?(.actual) }
}
