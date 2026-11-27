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
    private enum Row { case header(String), capture(CaptureRecord) }
    private var rows: [Row] = []
    private var records: [CaptureRecord] { rows.compactMap { if case .capture(let r) = $0 { r } else { nil } } }
    /// Bounded: the system evicts thumbnails under memory pressure.
    private let thumbnails = NSCache<NSString, CGImage>()
    private var suppressSelection = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: .init("thumb"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 122
        table.style = .plain
        table.intercellSpacing = NSSize(width: 0, height: 6)
        table.backgroundColor = NSColor(white: 0.09, alpha: 1)
        thumbnails.countLimit = 200
        table.dataSource = self
        table.delegate = self
        table.onDelete = { [weak self] in
            guard let self, let record = self.record(at: self.table.selectedRow) else { return }
            self.onDelete?(record)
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

    private func record(at row: Int) -> CaptureRecord? {
        guard rows.indices.contains(row), case .capture(let r) = rows[row] else { return nil }
        return r
    }

    private func row(of name: String) -> Int? {
        rows.firstIndex { if case .capture(let r) = $0 { r.name == name } else { false } }
    }

    /// Captures grouped under Today, Yesterday or the date.
    func reload() {
        let calendar = Calendar.current
        var built: [Row] = []
        var lastDay: Date?
        for r in CaptureStore(folder: CaptureSettings.folder).list() {
            let day = calendar.startOfDay(for: r.date)
            if day != lastDay {
                lastDay = day
                let title = calendar.isDateInToday(r.date) ? "Today"
                    : calendar.isDateInYesterday(r.date) ? "Yesterday"
                    : Self.dayFormatter.string(from: r.date)
                built.append(.header(title))
            }
            built.append(.capture(r))
        }
        rows = built
        suppressSelection = true
        table.reloadData()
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
        if let i = row(of: record.name) {
            table.reloadData(forRowIndexes: [i], columnIndexes: [0])
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { true } else { false }
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { 24 } else { 122 }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { record(at: row) != nil }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard case .capture(let record) = rows[row] else {
            guard case .header(let title) = rows[row] else { return nil }
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label
        }
        let cell = (tableView.makeView(withIdentifier: .init("cell"), owner: nil) as? ThumbnailCell) ?? ThumbnailCell()
        cell.time.stringValue = Self.timeFormatter.string(from: record.date)
        if let thumb = thumbnails.object(forKey: record.name as NSString) {
            cell.thumb.image = NSImage(cgImage: thumb, size: .zero)
        } else {
            cell.thumb.image = nil
            let url = record.pngURL, name = record.name
            DispatchQueue.global(qos: .userInitiated).async {
                guard let thumb = Self.thumbnail(url) else { return }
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
        guard !suppressSelection, let record = record(at: table.selectedRow) else { return }
        onSelect?(record)
    }

    nonisolated private static func thumbnail(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 320,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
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

private final class ThumbnailCell: NSView {
    let thumb = NSImageView()
    let time = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = .init("cell")
        thumb.imageScaling = .scaleProportionallyUpOrDown
        time.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        time.textColor = .secondaryLabelColor
        time.alignment = .center
        for v in [thumb, time] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            thumb.heightAnchor.constraint(equalToConstant: 100),
            time.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 2),
            time.leadingAnchor.constraint(equalTo: leadingAnchor),
            time.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }
}

private final class DeletableTable: NSTableView {
    var onDelete: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete?() } else { super.keyDown(with: event) }
    }
}
