import Foundation

/// ROADMAP.md Phase U1: one abstract intent layer between raw input and what
/// it does (UI design doc SS2: "Build one abstract intent layer ... map each
/// input device to it through swappable presets. Never tie a tool to one
/// kind of input.")
///
/// `MetalView` still owns the UIKit recognizers and the raw-touch stream --
/// that's the only place touches exist -- but it no longer decides what a
/// gesture *means*. It describes the gesture (`RawGesture`) and the moment
/// (`IntentContext`), asks `IntentMapper`, and carries out the answer.
public enum InputIntent: Hashable, Sendable {
    case orbit
    case pan
    case zoom
    /// Toggle what's under the touch in or out of the selection.
    case select
    /// Select upward: face -> its body (doc SS4).
    case selectUpward
    /// Look straight at what's under the touch (doc SS2/SS8: finger
    /// double-tap a face). The App layer decides what that means for the
    /// target -- a flat face starts a sketch on it (Phase U4).
    case lookAt
    /// Draw with the armed pen.
    case drawStroke
    /// Drag the handle (or sketch point/dimension) under the touch.
    case dragHandle
    /// Drag out a rectangle; what's wholly inside is selected (ROADMAP.md
    /// Phase U10 ⚠, UI design doc SS4: "Drag across the canvas to box-select").
    case boxSelect
    case ignore
}

public enum PointerKind: Hashable, Sendable {
    case finger
    case pencil
}

/// A gesture as `MetalView` sees it, before anyone decides what it's for.
public enum RawGesture: Hashable, Sendable {
    case drag(PointerKind, touches: Int)
    case pinch
    case twist
    case tap(PointerKind)
    case doubleTap(PointerKind)
    /// Press and hold, then drag (U10: a finger's way to box-select, since a
    /// plain one-finger drag orbits).
    case longPressDrag(PointerKind)
}

/// What's true at the moment of the gesture.
public struct IntentContext: Hashable, Sendable {
    /// A sketch is open with a pen armed.
    public var drawToolArmed: Bool
    /// The touch landed on something draggable (a handle, sketch point,
    /// dimension, or the body of the sketch selection).
    public var overHandle: Bool
    /// Settings: a two-finger twist orbits (doc SS2: "optional setting").
    public var twistOrbits: Bool

    public init(drawToolArmed: Bool = false, overHandle: Bool = false, twistOrbits: Bool = false) {
        self.drawToolArmed = drawToolArmed
        self.overHandle = overHandle
        self.twistOrbits = twistOrbits
    }
}

/// How hands and pen divide the work (doc SS2, with ROADMAP.md's U-phase
/// deviation 1).
public enum InputPreset: String, CaseIterable, Codable, Hashable, Sendable {
    /// The doc's model: fingers navigate, the pen creates. One finger always
    /// orbits; only the Pencil draws.
    case touchAndPen
    /// No Pencil: with a pen armed, one finger draws and two navigate
    /// (twist orbits); otherwise one finger orbits. Without this a device
    /// with no Pencil couldn't draw at all.
    case fingerOnly
}

/// The user's choice in settings. `automatic` is Finger-only until a Pencil
/// touch has been seen on this device, then Touch + Pen.
public enum InputPresetSetting: String, CaseIterable, Codable, Hashable, Sendable {
    case automatic
    case touchAndPen
    case fingerOnly

    public func resolved(pencilSeen: Bool) -> InputPreset {
        switch self {
        case .automatic: return pencilSeen ? .touchAndPen : .fingerOnly
        case .touchAndPen: return .touchAndPen
        case .fingerOnly: return .fingerOnly
        }
    }
}

public enum IntentMapper {
    public static func intent(for gesture: RawGesture, context: IntentContext, preset: InputPreset) -> InputIntent {
        switch gesture {
        case .pinch:
            return .zoom
        case .drag(_, let touches) where touches >= 2:
            return .pan
        case .twist:
            // Finger-only with a pen armed has given one-finger orbit to
            // drawing, so the twist is how it orbits at all.
            if preset == .fingerOnly && context.drawToolArmed { return .orbit }
            return context.twistOrbits ? .orbit : .ignore
        case .drag(.finger, _):
            if context.overHandle { return .dragHandle }
            if preset == .fingerOnly && context.drawToolArmed { return .drawStroke }
            return .orbit
        case .drag(.pencil, _):
            if context.drawToolArmed { return .drawStroke }
            if context.overHandle { return .dragHandle }
            return .boxSelect // ROADMAP.md Phase U10 ⚠
        case .tap:
            return .select
        case .doubleTap(.finger):
            return .lookAt
        case .doubleTap(.pencil):
            return .selectUpward
        case .longPressDrag:
            return context.drawToolArmed ? .drawStroke : .boxSelect
        }
    }

    /// Whether a one-finger drag should be left to the raw-touch stream
    /// (drawing, dragging) rather than the orbit recognizer -- what
    /// `MetalView` enables and disables its recognizers by.
    public static func oneFingerDragIsCamera(context: IntentContext, preset: InputPreset) -> Bool {
        intent(for: .drag(.finger, touches: 1), context: context, preset: preset) == .orbit
    }
}
