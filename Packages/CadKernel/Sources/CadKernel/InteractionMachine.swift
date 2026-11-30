import Foundation

/// ROADMAP.md Phase U1: what the user is in the middle of (UI design doc
/// SS12, "Interaction state machine: idle / hover / selecting / tool-active /
/// handle-drag / sketch").
///
/// Replaces a spread of independent booleans the App layer kept --
/// `moveToolActive`, `measureToolActive`, `isChoosingSurface`,
/// `pointDimensionMode`, `toolMode` -- any two of which could be true at once
/// with nothing saying which won. One state, explicit transitions; an event
/// that makes no sense in the current state is refused (`send` returns false)
/// rather than half-applied. Hover is a renderer-only concern (it never
/// changes what a tap does), so it isn't a state here.
public enum InteractionState: Hashable, Sendable {
    /// Nothing selected, no tool.
    case idle
    /// Something selected, no tool -- the Smart menu's moment.
    case selecting
    /// A modal tool is running (its panel is up, taps feed it).
    case toolActive(ToolID)
    /// A sketch is open; `drawTool` is the armed pen, nil for select.
    case sketch(drawTool: SketchDrawTool?)
    /// A handle is being dragged; ends back where it started.
    case handleDrag(HandleKind)
}

public enum SketchDrawTool: String, CaseIterable, Hashable, Sendable {
    /// Arc (three points), Centre Arc, Polygon, Point and Trim since U9 --
    /// Trim is a pen too: armed, a tap cuts instead of selecting. Extend
    /// (U12) likewise: a tap lengthens.
    case line, rectangle, circle, arc, arcCenter, polygon, point, trim, extend
    /// HANDOFF 6.6.12: a rounded slot along the stroke.
    case slot
    /// U13: a tap places text there.
    case text

    public var toolID: ToolID {
        switch self {
        case .line: return .line
        case .rectangle: return .rectangle
        case .circle: return .circle
        case .arc: return .arc
        case .arcCenter: return .arc // one Arc tool, two forms (U13)
        case .polygon: return .polygon
        case .slot: return .slot
        case .point: return .point
        case .trim: return .trim
        case .extend: return .extend
        case .text: return .text
        }
    }

    public init?(_ tool: ToolID) {
        switch tool {
        case .line: self = .line
        case .rectangle: self = .rectangle
        case .circle: self = .circle
        case .arc: self = .arc
        case .polygon: self = .polygon
        case .slot: self = .slot
        case .point: self = .point
        case .trim: self = .trim
        case .extend: self = .extend
        case .text: self = .text
        default: return nil
        }
    }
}

public enum HandleKind: Hashable, Sendable {
    case extrude
    case move(axis: Int)
    case sketchPoint
    case sketchSelection
    case dimension
}

public enum InteractionEvent: Hashable, Sendable {
    case selectionChanged(isEmpty: Bool)
    /// A tool was picked. Modal tools become `toolActive`; picking the active
    /// one again turns it off. Non-modal tools act at once and leave the state
    /// alone.
    case invoke(ToolID)
    /// The active tool finished or was cancelled.
    case endTool
    case openSketch(drawTool: SketchDrawTool?)
    /// Arms a pen, or (`nil`, or the armed one again) goes back to select.
    case armSketchTool(SketchDrawTool?)
    case closeSketch
    case beginHandleDrag(HandleKind)
    case endHandleDrag
}

public struct InteractionMachine: Hashable, Sendable {
    public private(set) var state: InteractionState = .idle
    /// Where a handle drag returns to.
    private var resumeState: InteractionState?
    private var selectionIsEmpty = true

    public init() {}

    @discardableResult
    public mutating func send(_ event: InteractionEvent) -> Bool {
        switch (state, event) {
        case (_, .selectionChanged(let isEmpty)):
            selectionIsEmpty = isEmpty
            switch state {
            case .idle, .selecting: state = restingState
            default: break
            }
            return true

        case (.handleDrag, .endHandleDrag):
            state = resumeState ?? restingState
            resumeState = nil
            return true
        case (.handleDrag, _):
            return false // a drag finishes before anything else starts
        case (_, .beginHandleDrag(let kind)):
            resumeState = state
            state = .handleDrag(kind)
            return true
        case (_, .endHandleDrag):
            return false

        case (.sketch(let armed), .armSketchTool(let tool)):
            state = .sketch(drawTool: tool == armed ? nil : tool)
            return true
        case (.sketch, .closeSketch):
            state = .idle
            selectionIsEmpty = true
            return true
        case (.sketch, .invoke(let tool)):
            // A sketch tool acts on the sketch selection; a pen arms.
            if let pen = SketchDrawTool(tool) {
                // Either form of the armed tool (Arc's two, U13) counts as it.
                if case .sketch(let armed) = state { state = .sketch(drawTool: armed?.toolID == pen.toolID ? nil : pen) }
                return true
            }
            return ToolRegistry.spec(tool).context == .sketch
        case (.sketch(let armed), .endTool):
            // Esc/cancel while drawing puts the pen down; it never closes the sketch.
            if armed != nil { state = .sketch(drawTool: nil) }
            return true
        case (.sketch, _):
            return false

        case (_, .openSketch(let tool)):
            state = .sketch(drawTool: tool)
            selectionIsEmpty = true
            return true

        case (.toolActive(let active), .invoke(let tool)):
            let spec = ToolRegistry.spec(tool)
            guard spec.context == .model else { return false }
            if tool == active {
                state = restingState
            } else if spec.isModal {
                state = .toolActive(tool)
            }
            return true
        case (.toolActive, .endTool):
            state = restingState
            return true

        case (.idle, .invoke(let tool)), (.selecting, .invoke(let tool)):
            let spec = ToolRegistry.spec(tool)
            guard spec.context == .model else { return false }
            if spec.isModal { state = .toolActive(tool) }
            return true

        case (_, .armSketchTool), (_, .closeSketch), (_, .endTool):
            return false
        }
    }

    private var restingState: InteractionState { selectionIsEmpty ? .idle : .selecting }

    // MARK: Reading

    public var isSketching: Bool {
        if case .sketch = effectiveState { return true }
        return false
    }

    /// The armed pen, if a sketch is open and one is.
    public var drawTool: SketchDrawTool? {
        if case .sketch(let tool) = effectiveState { return tool }
        return nil
    }

    public var activeTool: ToolID? {
        if case .toolActive(let tool) = effectiveState { return tool }
        return nil
    }

    public var isDraggingHandle: Bool {
        if case .handleDrag = state { return true }
        return false
    }

    /// The state underneath a handle drag -- a drag of the Move arrows is
    /// still "the Move tool is active" as far as the panel is concerned.
    public var effectiveState: InteractionState {
        if case .handleDrag = state { return resumeState ?? restingState }
        return state
    }
}
