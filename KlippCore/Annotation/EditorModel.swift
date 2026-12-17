import CoreGraphics
import Foundation

/// Editing state for one screenshot: shapes, selection, undo and redo. Every finished edit is one
/// undo step; live changes during a drag are applied with `preview` and committed once at the end.
public struct EditorModel: Sendable {
    struct State: Equatable, Sendable { var shapes: [Annotation]; var crop: CGRect?; var expansion: CGRect? = nil }

    private var state: State { didSet { if state != oldValue { revision += 1 } } }
    public var shapes: [Annotation] { state.shapes }
    /// Visible part of the screenshot; part of the undo history like the shapes.
    public var crop: CGRect? { state.crop }
    /// Where the screenshot now lies in the screen frame it was cut from, once expanded in this
    /// session; nil shows it as opened. Part of the undo history, so an expansion undoes in one step.
    public var expansion: CGRect? { state.expansion }
    /// Changes whenever the shapes change (not on selection): the editor saves only when it moved.
    public private(set) var revision = 0
    /// Selected shapes; several with the select tool (marquee or Shift-click).
    public var selection: Set<UUID> = []
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    /// State at the start of a live change, so the whole drag undoes as one step.
    private var liveStart: State?
    /// The state the last nudge produced and its selection: the next nudge joins its undo step.
    private var nudgeResult: State?
    private var nudgeIDs: Set<UUID> = []

    public init(shapes: [Annotation] = [], crop: CGRect? = nil) { state = State(shapes: shapes, crop: crop) }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    /// The selected shape when exactly one is selected (handles and toolbar style follow it).
    public var selected: Annotation? { selection.count == 1 ? shapes.first { selection.contains($0.id) } : nil }
    public var selectedShapes: [Annotation] { shapes.filter { selection.contains($0.id) } }

    /// Applies a change as one undo step.
    public mutating func commit(_ change: (inout [Annotation]) -> Void) {
        endLive()
        var next = state
        change(&next.shapes)
        apply(next)
    }

    /// Sets or clears the crop as one undo step.
    public mutating func setCrop(_ crop: CGRect?) {
        endLive()
        var next = state
        next.crop = crop
        apply(next)
    }

    /// Expands the screenshot to `area` of its screen frame as one undo step. The shapes move with
    /// the pixels under them by `shift` (the old top-left in the new image); the crop goes, so the
    /// whole expanded image shows.
    public mutating func expand(to area: CGRect, shift: CGVector) {
        endLive()
        var next = state
        next.shapes = next.shapes.map { $0.moved(by: shift) }
        next.crop = nil
        next.expansion = area
        apply(next)
    }

    /// Changes the crop while it is being dragged; call `endLive` when done.
    public mutating func previewCrop(_ crop: CGRect?) {
        if liveStart == nil { liveStart = state }
        state.crop = crop
    }

    private mutating func apply(_ next: State) {
        guard next != state else { return }
        undoStack.append(state)
        redoStack.removeAll()
        state = next
    }

    /// Applies a change that is still in progress (drawing, dragging); call `endLive` when done.
    public mutating func preview(_ change: (inout [Annotation]) -> Void) {
        if liveStart == nil { liveStart = state }
        change(&state.shapes)
    }

    public mutating func endLive() {
        guard let start = liveStart else { return }
        liveStart = nil
        guard start != state else { return }
        undoStack.append(start)
        redoStack.removeAll()
    }

    public var isLive: Bool { liveStart != nil }

    /// Drops an in-progress change entirely, leaving no undo step (an empty new text, a click that
    /// did not draw anything).
    public mutating func cancelLive() {
        guard let start = liveStart else { return }
        liveStart = nil
        state = start
        pruneSelection()
    }

    public mutating func undo() {
        endLive()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(state)
        state = previous
        pruneSelection()
    }

    public mutating func redo() {
        endLive()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        state = next
        pruneSelection()
    }

    /// Topmost shape under `p`.
    public func shape(at p: CGPoint, renderer: AnnotationRenderer) -> Annotation? {
        shapes.last { renderer.hitTest($0, at: p) }
    }

    public mutating func update(_ id: UUID, _ change: (inout Annotation) -> Void) {
        commit { shapes in
            guard let i = shapes.firstIndex(where: { $0.id == id }) else { return }
            change(&shapes[i])
        }
    }

    public mutating func delete(_ ids: Set<UUID>) {
        commit { $0.removeAll { ids.contains($0.id) } }
        pruneSelection()
    }

    public mutating func delete(_ id: UUID) { delete([id]) }

    /// Removes every annotation, as one undo step.
    public mutating func clearAll() {
        commit { $0.removeAll() }
        selection = []
    }

    /// Changes every selected shape as one undo step.
    public mutating func updateSelection(_ change: (inout Annotation) -> Void) {
        let ids = selection
        commit { shapes in
            for i in shapes.indices where ids.contains(shapes[i].id) { change(&shapes[i]) }
        }
    }

    /// Copies of the selected shapes moved by `offset`, added on top and selected (Cmd+D).
    public mutating func duplicateSelection(offset: CGVector) {
        let copies = selectedShapes.map { s -> Annotation in var c = s.moved(by: offset); c.id = UUID(); return c }
        insert(copies)
    }

    /// Adds shapes (from Cmd+V) with fresh ids and selects them.
    public mutating func insert(_ new: [Annotation]) {
        guard !new.isEmpty else { return }
        let fresh = new.map { s -> Annotation in var c = s; c.id = UUID(); return c }
        commit { $0 += fresh }
        selection = Set(fresh.map(\.id))
    }

    /// Brings the selected shapes to the top, keeping their order among themselves, as part of the
    /// live change (a click that raises a shape and the drag after it undo as one step). Markers and
    /// spotlights keep their own bottom layer whatever their place in the list.
    public mutating func raiseSelection() {
        let ids = selection
        let raised = shapes.filter { ids.contains($0.id) }
        guard !raised.isEmpty, shapes.suffix(raised.count).map(\.id) != raised.map(\.id) else { return }
        preview { shapes in
            shapes.removeAll { ids.contains($0.id) }
            shapes += raised
        }
    }

    /// Moves the selected shapes (arrow keys). With `limit` and `bounds` the move is cut short so the
    /// selection stays inside `limit`. A run of nudges of the same selection is one undo step.
    public mutating func nudgeSelection(by d: CGVector, within limit: CGRect? = nil, bounds: ((Annotation) -> CGRect)? = nil) {
        guard d.dx.isFinite, d.dy.isFinite else { return }
        let ids = selection
        var d = d
        if let limit, let bounds {
            let box = selectedShapes.map(bounds).reduce(CGRect.null) { $0.union($1) }
            if !box.isNull {
                d.dx = Self.clamp(d.dx, lo: limit.minX - box.minX, hi: limit.maxX - box.maxX)
                d.dy = Self.clamp(d.dy, lo: limit.minY - box.minY, hi: limit.maxY - box.maxY)
            }
        }
        guard d != .zero else { return }
        let merge = nudgeResult == state && nudgeIDs == ids && !undoStack.isEmpty
        var next = state
        for i in next.shapes.indices where ids.contains(next.shapes[i].id) { next.shapes[i] = next.shapes[i].moved(by: d) }
        if merge { endLive(); state = next } else { commit { $0 = next.shapes } }
        nudgeResult = state
        nudgeIDs = ids
    }

    /// Only the outward part of a move is cut: a selection already past the limit may still move back in.
    private static func clamp(_ v: CGFloat, lo: CGFloat, hi: CGFloat) -> CGFloat {
        v < 0 ? max(v, min(lo, 0)) : min(v, max(hi, 0))
    }

    /// Shapes whose area touches `rect` (marquee selection).
    public func shapes(in rect: CGRect, renderer: AnnotationRenderer) -> Set<UUID> {
        Set(shapes.filter { renderer.bounds($0).intersects(rect) }.map(\.id))
    }

    private mutating func pruneSelection() {
        let ids = Set(shapes.map(\.id))
        selection = selection.intersection(ids)
    }
}
