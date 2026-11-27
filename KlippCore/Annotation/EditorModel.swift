import CoreGraphics
import Foundation

/// Editing state for one screenshot: shapes, selection, undo and redo. Every finished edit is one
/// undo step; live changes during a drag are applied with `preview` and committed once at the end.
public struct EditorModel: Sendable {
    public private(set) var shapes: [Annotation] { didSet { if shapes != oldValue { revision += 1 } } }
    /// Changes whenever the shapes change (not on selection): the editor saves only when it moved.
    public private(set) var revision = 0
    /// Selected shapes; several with the select tool (marquee or Shift-click).
    public var selection: Set<UUID> = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    /// Shapes at the start of a live change, so the whole drag undoes as one step.
    private var liveStart: [Annotation]?

    public init(shapes: [Annotation] = []) { self.shapes = shapes }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    /// The selected shape when exactly one is selected (handles and toolbar style follow it).
    public var selected: Annotation? { selection.count == 1 ? shapes.first { selection.contains($0.id) } : nil }
    public var selectedShapes: [Annotation] { shapes.filter { selection.contains($0.id) } }

    /// Applies a change as one undo step.
    public mutating func commit(_ change: (inout [Annotation]) -> Void) {
        endLive()
        var next = shapes
        change(&next)
        guard next != shapes else { return }
        undoStack.append(shapes)
        redoStack.removeAll()
        shapes = next
    }

    /// Applies a change that is still in progress (drawing, dragging); call `endLive` when done.
    public mutating func preview(_ change: (inout [Annotation]) -> Void) {
        if liveStart == nil { liveStart = shapes }
        change(&shapes)
    }

    public mutating func endLive() {
        guard let start = liveStart else { return }
        liveStart = nil
        guard start != shapes else { return }
        undoStack.append(start)
        redoStack.removeAll()
    }

    public var isLive: Bool { liveStart != nil }

    /// Drops an in-progress change entirely, leaving no undo step (an empty new text, a click that
    /// did not draw anything).
    public mutating func cancelLive() {
        guard let start = liveStart else { return }
        liveStart = nil
        shapes = start
        pruneSelection()
    }

    public mutating func undo() {
        endLive()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(shapes)
        shapes = previous
        pruneSelection()
    }

    public mutating func redo() {
        endLive()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(shapes)
        shapes = next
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

    /// Shapes whose area touches `rect` (marquee selection).
    public func shapes(in rect: CGRect, renderer: AnnotationRenderer) -> Set<UUID> {
        Set(shapes.filter { renderer.bounds($0).intersects(rect) }.map(\.id))
    }

    private mutating func pruneSelection() {
        let ids = Set(shapes.map(\.id))
        selection = selection.intersection(ids)
    }
}
