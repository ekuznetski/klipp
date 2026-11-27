import AppKit
import ImageIO
import KlippCore

/// Thumbnails of the history, newest first. Click opens, Delete moves to the Trash.
/// Thumbnails are decoded off the main thread at strip size and cached.
@MainActor
final class HistorySidebar: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: ((CaptureRecord) -> Void)?
    var onDelete: ((CaptureRecord) -> Void)?

    private let table = DeletableTable()
    private var records: [CaptureRecord] = []
    /// Bounded: the system evicts thumbnails under memory pressure.
    private let thumbnails = NSCache<NSString, CGImage>()
    private var suppressSelection = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: .init("thumb"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 104
        table.intercellSpacing = NSSize(width: 0, height: 6)
        table.backgroundColor = NSColor(white: 0.09, alpha: 1)
        thumbnails.countLimit = 200
        table.dataSource = self
        table.delegate = self
        table.onDelete = { [weak self] in
            guard let self, self.table.selectedRow >= 0 else { return }
            self.onDelete?(self.records[self.table.selectedRow])
        }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func reload() {
        records = CaptureStore(folder: CaptureSettings.folder).list()
        suppressSelection = true
        table.reloadData()
        suppressSelection = false
    }

    func select(_ record: CaptureRecord?) {
        suppressSelection = true
        if let record, let i = records.firstIndex(where: { $0.name == record.name }) {
            table.selectRowIndexes([i], byExtendingSelection: false)
            table.scrollRowToVisible(i)
        } else {
            table.deselectAll(nil)
        }
        suppressSelection = false
    }

    func refreshThumbnail(_ record: CaptureRecord) {
        thumbnails.removeObject(forKey: record.name as NSString)
        if let i = records.firstIndex(where: { $0.name == record.name }) {
            table.reloadData(forRowIndexes: [i], columnIndexes: [0])
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { records.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let record = records[row]
        let cell = (tableView.makeView(withIdentifier: .init("cell"), owner: nil) as? NSImageView) ?? {
            let v = NSImageView()
            v.identifier = .init("cell")
            v.imageScaling = .scaleProportionallyUpOrDown
            return v
        }()
        if let thumb = thumbnails.object(forKey: record.name as NSString) {
            cell.image = NSImage(cgImage: thumb, size: .zero)
        } else {
            cell.image = nil
            let url = record.pngURL, name = record.name
            DispatchQueue.global(qos: .userInitiated).async {
                guard let thumb = Self.thumbnail(url) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self.thumbnails.setObject(thumb, forKey: name as NSString)
                    if let i = self.records.firstIndex(where: { $0.name == name }) {
                        self.table.reloadData(forRowIndexes: [i], columnIndexes: [0])
                    }
                } }
            }
        }
        cell.toolTip = record.name
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelection, table.selectedRow >= 0 else { return }
        onSelect?(records[table.selectedRow])
    }

    nonisolated private static func thumbnail(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 320,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }
}

private final class DeletableTable: NSTableView {
    var onDelete: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete?() } else { super.keyDown(with: event) }
    }
}
