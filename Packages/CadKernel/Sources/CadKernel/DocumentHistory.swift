/// Undo/redo over `Document` *values*, not geometry (cad-app-design.md
/// SS10): because `Document` is a value type, undo is just restoring a
/// prior value. Pure, no OCCT/kernel dependency.
public final class DocumentHistory {
    private var undoStack: [Document] = []
    private var redoStack: [Document] = []
    private var isCoalescing = false

    public private(set) var current: Document

    public init(initial: Document) {
        self.current = initial
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Commits `document` as one distinct undo entry.
    public func commit(_ document: Document) {
        guard document != current else { return }
        undoStack.append(current)
        redoStack.removeAll()
        current = document
    }

    /// Starts a coalescing run (e.g. a Pencil drag): the many `update(_:)`
    /// calls during the run share a single undo entry, pushed once here
    /// against the value from just before the run started.
    public func beginCoalescing() {
        guard !isCoalescing else { return }
        isCoalescing = true
        undoStack.append(current)
        redoStack.removeAll()
    }

    /// Updates the live value mid-run without pushing another undo entry.
    /// Only valid between `beginCoalescing()` and `endCoalescing()`.
    public func update(_ document: Document) {
        precondition(isCoalescing, "DocumentHistory.update(_:) called outside a coalescing run -- use commit(_:) for a one-shot change")
        current = document
    }

    /// Ends the run. If nothing actually changed, the undo entry pushed by
    /// `beginCoalescing()` is popped back off rather than left as a no-op
    /// undo step.
    public func endCoalescing() {
        guard isCoalescing else { return }
        isCoalescing = false
        if let last = undoStack.last, last == current {
            undoStack.removeLast()
        }
    }

    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(current)
        current = previous
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(current)
        current = next
    }
}

/// Undo/redo over any value (ROADMAP.md U13): the open sketch's own history.
/// An open sketch is session state -- it only reaches the document, and so
/// `DocumentHistory`, on Finish -- so Undo mid-sketch used to skip everything
/// drawn and take away the step before the sketch (the box it sat on).
public struct ValueHistory<Value: Equatable> {
    private var undoStack: [Value] = []
    private var redoStack: [Value] = []
    public private(set) var current: Value

    public init(initial: Value) {
        current = initial
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// `value` as one undo step; the same value again is no step.
    public mutating func commit(_ value: Value) {
        guard value != current else { return }
        undoStack.append(current)
        redoStack.removeAll()
        current = value
    }

    @discardableResult
    public mutating func undo() -> Value? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        current = previous
        return previous
    }

    @discardableResult
    public mutating func redo() -> Value? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        current = next
        return next
    }
}
