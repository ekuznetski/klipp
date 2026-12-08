import AppKit
import ImageIO
import KlippCore
import QuickLookUI

/// Thumbnails of the history, newest first. Click opens; Cmd- or Shift-click selects several to copy,
/// drag or delete together; the right-click menu has the rest. Delete moves to the Trash.
/// Thumbnails are decoded off the main thread at strip size and cached.
@MainActor
final class HistorySidebar: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSSearchFieldDelegate {
    var onSelect: ((CaptureRecord) -> Void)?
    var onDelete: (([CaptureRecord]) -> Void)?
    var onCopy: (([CaptureRecord]) -> Void)?
    var onCopyText: ((CaptureRecord) -> Void)?
    var onStitch: (([CaptureRecord], Stitch.Direction, Int) -> Void)?
    var onCompare: ((CaptureRecord, CaptureRecord) -> Void)?

    private let table = DeletableTable()
    /// Finds screenshots by the text on them, their captions and the app or window they came from.
    private let search = NSSearchField()
    private var allRecords: [CaptureRecord] = []
    /// What each screenshot can be found by, read from disk once per screenshot.
    private var searchable: [String: String] = [:]
    private enum Row { case header(String), capture(CaptureRecord) }
    private var rows: [Row] = []
    private var records: [CaptureRecord] { rows.compactMap { if case .capture(let r) = $0 { r } else { nil } } }
    /// Bounded: the system evicts thumbnails under memory pressure.
    private let thumbnails = NSCache<NSString, Thumbnail>()
    private var suppressSelection = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: .init("thumb"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 144
        table.style = .inset  // rounded native selection
        table.intercellSpacing = NSSize(width: 0, height: 6)
        table.backgroundColor = NSColor(white: 0.10, alpha: 1)
        table.floatsGroupRows = false
        thumbnails.countLimit = 200
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.onDelete = { [weak self] in
            guard let self, !self.selectedRecords.isEmpty else { return }
            self.onDelete?(self.selectedRecords)
        }
        table.previewURLs = { [weak self] in self?.selectedRecords.map(\.pngURL) ?? [] }
        table.onCopy = { [weak self] in
            guard let self, !self.selectedRecords.isEmpty else { return }
            self.onCopy?(self.selectedRecords)
        }
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.10, alpha: 1).cgColor  // the search area matches the list
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        search.placeholderString = "Search text, app"
        search.controlSize = .regular
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(searchChanged)
        search.translatesAutoresizingMaskIntoConstraints = false
        addSubview(search)
        NSLayoutConstraint.activate([
            search.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            search.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            // Below the window's traffic lights, which sit over the sidebar.
            search.topAnchor.constraint(equalTo: topAnchor, constant: 38),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        TextIndex.shared.onIndexed = { [weak self] name in
            guard let self else { return }
            self.searchable[name] = nil
            if !self.query.isEmpty { self.rebuildRows() }
        }
    }

    required init?(coder: NSCoder) { nil }

    private var selectedRecords: [CaptureRecord] { table.selectedRowIndexes.compactMap(record(at:)) }

    /// What a right click acts on: the selection when the click is inside it, otherwise the row clicked.
    private var menuTargets: [CaptureRecord] {
        let clicked = table.clickedRow
        if table.selectedRowIndexes.contains(clicked) { return selectedRecords }
        return record(at: clicked).map { [$0] } ?? []
    }

    private func record(at row: Int) -> CaptureRecord? {
        guard rows.indices.contains(row), case .capture(let r) = rows[row] else { return nil }
        return r
    }

    /// The screenshot `step` rows below `current` (newer is up), or nil past either end.
    func record(after current: CaptureRecord?, step: Int) -> CaptureRecord? {
        let list = records
        guard let current, let i = list.firstIndex(where: { $0.name == current.name }) else { return list.first }
        return list.indices.contains(i + step) ? list[i + step] : nil
    }

    /// The visible screenshot to show once `removed` are deleted while `current` is open.
    func replacement(for current: CaptureRecord, removing removed: Set<String>) -> CaptureRecord? {
        let list = records
        guard let name = HistoryNeighbor.replacement(for: current.name, in: list.map(\.name), removing: removed) else { return nil }
        return list.first { $0.name == name }
    }

    private func row(of name: String) -> Int? {
        rows.firstIndex { if case .capture(let r) = $0 { r.name == name } else { false } }
    }

    private var query: String { search.stringValue.trimmingCharacters(in: .whitespaces) }

    /// Cmd+F: type to find a screenshot.
    func focusSearch() { window?.makeFirstResponder(search) }

    @objc private func searchChanged() { rebuildRows() }

    /// Esc in the field clears it and gives the keyboard back to the list.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        search.stringValue = ""
        rebuildRows()
        window?.makeFirstResponder(table)
        return true
    }

    private func searchableText(of record: CaptureRecord) -> String {
        if let cached = searchable[record.name] { return cached }
        let recognized = (try? Data(contentsOf: record.textURL)).map { String(decoding: $0, as: UTF8.self) }
        let document = (try? Data(contentsOf: record.annotationsURL)).flatMap { try? AnnotationDocument.decode($0, fallbackScale: 2) }
        let text = HistorySearch.searchableText(recognized: recognized, document: document, source: CaptureStore.source(of: record))
        searchable[record.name] = text
        return text
    }

    /// Re-reads the folder; screenshots without recognised text yet are read in the background.
    func reload() {
        allRecords = CaptureStore(folder: CaptureSettings.folder).list()
        searchable = [:]
        rebuildRows()
        TextIndex.shared.backfill(allRecords)
    }

    /// Captures matching the search, grouped under Today, Yesterday or the date.
    private func rebuildRows() {
        let selected = selectedRecords.map(\.name)
        let q = query
        let calendar = Calendar.current
        var built: [Row] = []
        let shown = allRecords.filter { q.isEmpty || HistorySearch.matches(q, in: searchableText(of: $0)) }
        let now = Date()
        let headers = HistoryGrouping.headers(for: shown.map(\.date), now: now, calendar: calendar)
        for (r, section) in zip(shown, headers) {
            if let section {
                switch section {
                case .today: built.append(.header("Today"))
                case .yesterday: built.append(.header("Yesterday"))
                case .day(let day): built.append(.header(Self.dayFormatter.string(from: day)))
                }
            }
            built.append(.capture(r))
        }
        rows = built
        suppressSelection = true
        table.reloadData()
        let keep = IndexSet(selected.compactMap { row(of: $0) })
        table.selectRowIndexes(keep, byExtendingSelection: false)
        suppressSelection = false
    }

    func select(_ record: CaptureRecord?) {
        suppressSelection = true
        if let record, let i = row(of: record.name) {
            table.selectRowIndexes([i], byExtendingSelection: false)
            table.scrollRowToVisible(i)
        } else {
            table.deselectAll(nil)
        }
        suppressSelection = false
    }

    func refreshThumbnail(_ record: CaptureRecord) {
        thumbnails.removeObject(forKey: record.name as NSString)
        searchable[record.name] = nil  // captions may have changed
        if let i = row(of: record.name) {
            table.reloadData(forRowIndexes: [i], columnIndexes: [0])
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { true } else { false }
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { 28 } else { 144 }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { record(at: row) != nil }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard case .capture(let record) = rows[row] else {
            guard case .header(let title) = rows[row] else { return nil }
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            let header = NSView()
            header.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
                label.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            ])
            return header
        }
        let cell = (tableView.makeView(withIdentifier: .init("cell"), owner: nil) as? ThumbnailCell) ?? ThumbnailCell()
        let time = Self.timeFormatter.string(from: record.date)
        if let thumb = thumbnails.object(forKey: record.name as NSString) {
            cell.thumb.image = thumb.image
            cell.time.stringValue = "\(time)  \(thumb.pixelWidth)\u{00D7}\(thumb.pixelHeight)"
            cell.thumb.edited = thumb.edited
            cell.source.stringValue = thumb.source ?? ""
        } else {
            cell.thumb.image = nil
            cell.time.stringValue = time
            cell.thumb.edited = false
            cell.source.stringValue = ""
            let name = record.name
            Self.thumbnailQueue.async {
                guard let thumb = Self.thumbnail(record) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self.thumbnails.setObject(thumb, forKey: name as NSString)
                    if let i = self.row(of: name) {
                        self.table.reloadData(forRowIndexes: [i], columnIndexes: [0])
                    }
                } }
            }
        }
        cell.toolTip = record.name
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        // One row opens it; growing the selection with Cmd or Shift keeps the open screenshot.
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().reloadData() }
        guard !suppressSelection, table.selectedRowIndexes.count == 1, let record = record(at: table.selectedRow) else { return }
        onSelect?(record)
    }

    // MARK: Dragging out and the right-click menu

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        record(at: row).map { $0.pngURL as NSURL }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let targets = menuTargets
        guard !targets.isEmpty else { return }
        let several = targets.count > 1
        @discardableResult
        func add(_ title: String, to target: NSMenu? = nil, _ action: @escaping () -> Void) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
            let box = MenuAction(action)
            item.target = box
            item.representedObject = box
            (target ?? menu).addItem(item)
            return item
        }
        add(several ? "Copy \(targets.count) Screenshots" : "Copy") { [weak self] in self?.onCopy?(targets) }
        if !several { add("Copy Text") { [weak self] in self?.onCopyText?(targets[0]) } }
        if !several, let area = CaptureStore.source(of: targets[0])?.area {
            add("Recapture Same Area") { CaptureController.shared?.recapture(area) }
        }
        if several {
            // Oldest first, as the steps happened.
            let ordered = targets.sorted { $0.date < $1.date }
            // Each direction offers the gap; the last one picked is checked and used next time.
            for (title, direction) in [("Stitch Top to Bottom", Stitch.Direction.vertical), ("Stitch Side by Side", .horizontal)] {
                let gaps = NSMenu()
                for gap in Stitch.gaps {
                    let item = add(gap == 0 ? "No Gap" : "\(gap) px Gap", to: gaps) { [weak self] in
                        CaptureSettings.stitchGap = gap
                        self?.onStitch?(ordered, direction, gap)
                    }
                    item.state = gap == CaptureSettings.stitchGap ? .on : .off
                }
                let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                parent.submenu = gaps
                menu.addItem(parent)
            }
            if ordered.count == 2 { add("Compare") { [weak self] in self?.onCompare?(ordered[0], ordered[1]) } }
        }
        add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(targets.map(\.pngURL)) }
        menu.addItem(.separator())
        add(several ? "Move \(targets.count) to Trash" : "Move to Trash") { [weak self] in self?.onDelete?(targets) }
    }

    /// One decode at a time: ImageIO decodes the whole PNG even for a 320 px thumbnail, and decodes
    /// running side by side on the concurrent pool each leave megabytes of freed-but-resident heap
    /// behind (measured: 40 thumbnails, 69 MB concurrent against 24 MB serial).
    nonisolated private static let thumbnailQueue = DispatchQueue(label: "klipp.thumbnails", qos: .userInitiated)

    /// The strip-size image, the finished PNG's size (read from its header) and whether it has edits.
    nonisolated private static func thumbnail(_ record: CaptureRecord) -> Thumbnail? {
        guard let src = CGImageSourceCreateWithURL(record.pngURL as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 320,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let doc = (try? Data(contentsOf: record.annotationsURL)).flatMap { try? AnnotationDocument.decode($0, fallbackScale: 2) }
        let edited = doc.map { !$0.shapes.isEmpty || $0.crop != nil } ?? false
        return Thumbnail(image: image, pixelWidth: w, pixelHeight: h, edited: edited,
                         source: CaptureStore.source(of: record)?.summary)
    }
}

extension HistorySidebar {
    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()
}

private final class Thumbnail: @unchecked Sendable {
    let image: CGImage
    let pixelWidth: Int, pixelHeight: Int
    let edited: Bool
    /// "Safari - window title"; nil for screenshots taken before Klipp recorded it.
    let source: String?
    init(image: CGImage, pixelWidth: Int, pixelHeight: Int, edited: Bool, source: String?) {
        (self.image, self.pixelWidth, self.pixelHeight, self.edited, self.source) = (image, pixelWidth, pixelHeight, edited, source)
    }
}

private final class ThumbnailCell: NSView {
    let thumb = ThumbView()
    let time = NSTextField(labelWithString: "")
    /// The app and window the screenshot was taken from.
    let source = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = .init("cell")
        time.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        time.textColor = .secondaryLabelColor
        source.font = .systemFont(ofSize: 10)
        source.textColor = .tertiaryLabelColor
        source.lineBreakMode = .byTruncatingTail
        source.cell?.truncatesLastVisibleLine = true
        source.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [thumb, time, source] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        // One left edge for the image, the captions, the day header and the search field.
        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            thumb.heightAnchor.constraint(equalToConstant: 100),
            time.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 6),
            time.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            time.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            source.topAnchor.constraint(equalTo: time.bottomAnchor, constant: 2),
            source.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            source.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { nil }
}

/// The thumbnail at its own aspect, on the bottom of its box, with a faint edge so dark
/// screenshots do not merge with the dark list; the "edited" pencil sits on the image's corner.
private final class ThumbView: NSView {
    private let imageLayer = CALayer()
    private let badge = NSImageView()

    var image: CGImage? {
        didSet { imageLayer.contents = image; needsLayout = true }
    }
    var edited = false {
        didSet { badge.isHidden = !edited }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        imageLayer.cornerRadius = 4
        imageLayer.masksToBounds = true
        imageLayer.borderWidth = 1
        imageLayer.borderColor = NSColor(white: 1, alpha: 0.10).cgColor
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
        badge.image = NSImage(systemSymbolName: "pencil.circle.fill", accessibilityDescription: "Edited")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        badge.contentTintColor = .controlAccentColor
        badge.toolTip = "Edited"
        badge.isHidden = true
        addSubview(badge)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        var r = bounds
        if let image, image.width > 0, image.height > 0 {
            let fit = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
            let size = CGSize(width: (CGFloat(image.width) * fit).rounded(), height: (CGFloat(image.height) * fit).rounded())
            // On the bottom of the box: the caption keeps the same gap under every image, and the
            // spare height of wide shots goes between rows.
            r = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: bounds.height - size.height,
                       width: size.width, height: size.height)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = r
        CATransaction.commit()
        badge.frame = CGRect(x: r.maxX - 20, y: r.minY + 4, width: 16, height: 16)
    }
}

private final class DeletableTable: NSTableView, @MainActor QLPreviewPanelDataSource {
    var onDelete: (() -> Void)?
    var onCopy: (() -> Void)?
    /// The files Space shows in Quick Look: the selected screenshots.
    var previewURLs: (() -> [URL])?
    private var previewing: [URL] = []

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: onDelete?()
        case 49:  // Space: a large preview without opening the editor, as in Finder
            let panel = QLPreviewPanel.shared()!
            if panel.isVisible { panel.orderOut(nil) } else { panel.makeKeyAndOrderFront(nil) }
        default: super.keyDown(with: event)
        }
    }
    @objc func copy(_ sender: Any?) { onCopy?() }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    // Quick Look calls these on the main thread, but they are not marked as such.
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { MainActor.assumeIsolated { panel.dataSource = self } }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewing = previewURLs?() ?? []
        return previewing.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewing.indices.contains(index) ? previewing[index] as NSURL : nil
    }
}

/// A menu item's action as a closure; the item keeps it alive through `representedObject`.
final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}
