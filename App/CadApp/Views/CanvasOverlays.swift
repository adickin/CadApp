import SwiftUI
import simd
import CadKernel

/// Holds the latest screen-projected sketch dimension labels
/// (`Renderer.onLabelsProjected`, forwarded through `MetalView`) for the
/// SwiftUI `.overlay` in `ContentView.body` -- a separate `ObservableObject`
/// rather than `AppModel` state, since it's re-published every rendered
/// frame while sketching (camera tracking) and has no business being part
/// of `AppModel`'s own document/undo state.
final class SketchLabelOverlay: ObservableObject {
    @Published var labels: [Renderer.ProjectedLabel] = []
}

/// A single dimension label -- tap to select it for numeric editing
/// (unchanged Phase 5b behavior), or drag it to reposition (ROADMAP.md
/// Phase 5h, fixed 5i). `@State private var dragAnchor` needs its own view
/// instance per label (SwiftUI gives each `ForEach` row one), which is why
/// this is a dedicated `View` rather than inlined in `ContentView.body`.
struct SketchDimensionLabelButton: View {
    let label: Renderer.ProjectedLabel
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    /// Where this label sat when the current drag started -- `nil` when no
    /// drag is in flight, which is also how a tap is told from a drag.
    /// Load-bearing, see `currentSketchPoint`.
    @State private var dragAnchor: CGPoint?

    /// How far the finger must travel before this stops being a tap.
    private static let dragThreshold: CGFloat = 4

    var body: some View {
        Text(label.text)
            .font(.caption2)
            .foregroundStyle(.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            // U13: a size the user hasn't set, on something not selected, is
            // faint -- still there to tap, but not competing with the
            // dimensions that matter.
            .opacity(label.emphasized || dragAnchor != nil ? 1 : 0.45)
            // Opaque, not `.thinMaterial`: the pill has to *break* the
            // dimension line it sits on for `|<---28.8--->|` to read as one
            // annotation rather than a number scribbled over a line
            // (ROADMAP.md Phase 5i). A translucent pill let the line show
            // straight through the digits.
            .background(.background, in: Capsule())
            .overlay(Capsule().strokeBorder(.tint.opacity(dragAnchor == nil ? 0.5 : 1),
                                            lineWidth: dragAnchor == nil ? 1 : 2))
            .contentShape(Capsule())
            .accessibilityAddTraits(.isButton)
            .position(label.screenPosition)
            // ROADMAP.md Phase 5j: one gesture doing both tap and drag,
            // rather than Phase 5h's `Button` + `simultaneousGesture` pair.
            // A `Button`'s own gesture and a simultaneous drag competing for
            // the same touch is exactly the kind of thing that works or
            // doesn't depending on SwiftUI version and enclosing style, and
            // this label is small enough that losing the race is invisible;
            // discriminating tap-from-drag by distance here is boring and
            // deterministic instead. `.global`, *not* the default `.local`:
            // this view moves during its own drag (the label follows the
            // dimension it's repositioning), and a `.local` translation is
            // measured in the moving view's own space, so it cancels itself
            // out as fast as the label tracks the finger. A global
            // translation is immune to that -- and since global and view
            // space differ only by a fixed offset, a delta in one is the
            // same delta in the other.
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if dragAnchor == nil {
                            let travelled = hypot(value.translation.width, value.translation.height)
                            guard travelled > Self.dragThreshold else { return } // still a tap
                            dragAnchor = label.screenPosition
                            model.beginDimensionDrag(for: label.id)
                        }
                        guard let local = currentSketchPoint(for: value) else { return }
                        model.sketchTouchMoved(local)
                    }
                    .onEnded { value in
                        guard dragAnchor != nil else {
                            model.selectDimensionLabel(label.id) // never moved: a tap
                            return
                        }
                        if let local = currentSketchPoint(for: value) {
                            model.sketchTouchEnded(local)
                        } else {
                            model.sketchTouchCancelled()
                        }
                        dragAnchor = nil
                    }
            )
    }

    /// The drag's current screen position, in the same view-coordinate space
    /// `label.screenPosition` (and so the unprojection) expects -- the *anchor*
    /// (this label's position when the drag began) plus the gesture's
    /// translation. Anchoring is what stops the drag running away: adding
    /// the cumulative translation to `label.screenPosition` instead, as
    /// Phase 5h did, fed the label's own live movement back in every frame,
    /// so each frame re-applied the whole translation from a position that
    /// had already moved by it and the dimension shot off the screen.
    private func currentSketchPoint(for value: DragGesture.Value) -> Point2? {
        guard let dragAnchor else { return nil }
        let current = CGPoint(
            x: dragAnchor.x + value.translation.width,
            y: dragAnchor.y + value.translation.height)
        return unprojector.unproject?(current)
    }
}

/// Holds the latest projected drag glyphs -- like `SketchLabelOverlay`,
/// kept out of `AppModel` since it republishes as the camera moves.
final class DragHandleOverlay: ObservableObject {
    @Published var handles: [Renderer.ProjectedHandle] = []
}

struct DragHandleLayer: View {
    @ObservedObject var overlay: DragHandleOverlay
    @ObservedObject var model: AppModel
    let unprojector: SketchPlaneUnprojector

    var body: some View {
        let geometries = model.dragHandles
        ForEach(overlay.handles, id: \.kind) { handle in
            if let geometry = geometries.first(where: { $0.kind == handle.kind }) {
                DragHandleView(handle: handle, geometry: geometry, model: model, unprojector: unprojector)
            }
        }
    }
}

/// The drag glyph (ROADMAP.md Phase 6e; U5 for every kind): an arrow along
/// the direction it drives -- the selected extrusion's length, a sketch
/// region's extrusion (out joins / in cuts on a face, UI design doc SS6), a
/// face's push/pull. Finger travel is converted to millimetres with the
/// arrow's on-screen scale, frozen at the start of the drag so the arrow
/// moving under the finger can't feed back into the conversion (the bug that
/// made the dimension-label drag run away in Phase 5h). The readout next to
/// it shows the live value; tapping it types one.
///
/// It sits beyond the projected outline of the face it drives (U5), not on
/// it, and a tap that doesn't drag goes through to the canvas (Phase 6l).
struct DragHandleView: View {
    let handle: Renderer.ProjectedHandle
    let geometry: AppModel.DragHandleGeometry
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    struct DragStart {
        let value: Double
        let direction: CGVector
        let pointsPerMM: CGFloat
        let symmetric: Bool
    }
    @State private var dragStart: DragStart?
    @State private var editing = false
    @Environment(\.canvasChromeInsets) private var chromeInsets

    /// How far the finger must travel before this stops being a tap.
    private static let dragThreshold: CGFloat = 4

    /// Beyond the face's outline along the arrow; if that's off screen (a big
    /// face, close up), beyond it the other way; failing both, held inside
    /// the view. The arrow's own direction still says which way is "out".
    static func placement(for handle: Renderer.ProjectedHandle, avoiding chrome: EdgeInsets) -> CGPoint {
        let standoff = max(50, handle.clearance + 30)
        let bounds = CGRect(x: chrome.leading, y: chrome.top,
                            width: handle.viewSize.width - chrome.leading - chrome.trailing,
                            height: handle.viewSize.height - chrome.top - chrome.bottom)
        let d = handle.screenDirection
        for sign: CGFloat in [1, -1] {
            let p = CGPoint(x: handle.screenPosition.x + d.dx * standoff * sign, y: handle.screenPosition.y + d.dy * standoff * sign)
            if bounds.contains(p) { return p }
        }
        let p = CGPoint(x: handle.screenPosition.x + d.dx * standoff, y: handle.screenPosition.y + d.dy * standoff)
        guard !bounds.isEmpty else { return p }
        return CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }

    private var identifier: String { handle.kind.identifier }

    var body: some View {
        let angle = Angle(radians: Double(atan2(handle.screenDirection.dy, handle.screenDirection.dx)) + .pi / 2)
        let position = Self.placement(for: handle, avoiding: chromeInsets)

        ZStack {
            arrow(angle: angle, position: position)
            // A sibling of the arrow, not inside it: a tap here must open the
            // numpad only, not also reach the arrow's tap-through gesture
            // (which, landing on the face, deselected it and ended the tool).
            Button { editing = true } label: {
                Text(LengthUnit.current.formatFixed(geometry.value))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(.tint.opacity(0.6)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(identifier).value")
            .popover(isPresented: $editing) {
                NumpadView(title: handle.kind.title, initial: LengthUnit.current.fromMM(geometry.value), unit: LengthUnit.current.symbol) {
                    model.setDragHandleValue(handle.kind, LengthUnit.current.toMM($0))
                }
                    .presentationCompactAdaptation(.popover)
            }
            .position(x: position.x, y: position.y + 40)
        }
    }

    private func arrow(angle: Angle, position: CGPoint) -> some View {
        ZStack {
            Circle().fill(Color.accentColor)
            Image(systemName: "arrow.up")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(angle)
        }
        .frame(width: 44, height: 44)
        .accessibilityIdentifier(identifier)
        .overlay(Circle().strokeBorder(.white.opacity(dragStart == nil ? 0.6 : 1), lineWidth: dragStart == nil ? 1 : 3))
        .shadow(radius: 3)
        .contentShape(Circle())
        .position(position)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if dragStart == nil {
                        guard hypot(value.translation.width, value.translation.height) > Self.dragThreshold else { return }
                        dragStart = DragStart(value: geometry.value, direction: handle.screenDirection,
                                              pointsPerMM: max(handle.pointsPerMM, 0.2), symmetric: geometry.symmetric)
                        model.beginDragHandle(handle.kind)
                    }
                    guard let start = dragStart else { return }
                    let along = value.translation.width * start.direction.dx + value.translation.height * start.direction.dy
                    // A symmetric extrusion's far end only travels half the change.
                    let mm = Double(along / start.pointsPerMM) * (start.symmetric ? 2 : 1)
                    // Fast drags snap (U12): flush with geometry, else round numbers.
                    let speed = Double(hypot(value.velocity.width, value.velocity.height))
                    model.updateDragHandle(handle.kind, value: ((start.value + mm) * 10).rounded() / 10,
                                           speed: speed, pointsPerMM: Double(start.pointsPerMM) / (start.symmetric ? 2 : 1))
                }
                .onEnded { _ in
                    guard dragStart != nil else {
                        unprojector.tap?(position) // never moved: a tap on what's underneath
                        return
                    }
                    model.endDragHandle(handle.kind)
                    dragStart = nil
                }
        )
    }
}

/// Holds the Move tool's projected axis arrows (kept out of `AppModel` for the
/// same reason as `ExtrudeHandleOverlay`).
final class MoveHandleOverlay: ObservableObject {
    @Published var handles: [Renderer.ProjectedMoveHandle] = []
}

struct MoveHandleLayer: View {
    @ObservedObject var overlay: MoveHandleOverlay
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    var body: some View {
        if model.moveToolActive, model.moveTargetDescription != nil {
            ForEach(overlay.handles) { handle in
                MoveHandleView(handle: handle, model: model, unprojector: unprojector)
            }
        }
    }
}

/// One axis arrow of the Move tool: drag along it to slide the body; tap the
/// readout to type an exact offset. Same frozen-scale drag as
/// `ExtrudeHandleView`.
struct MoveHandleView: View {
    let handle: Renderer.ProjectedMoveHandle
    let model: AppModel
    let unprojector: SketchPlaneUnprojector
    /// How far the finger must travel before this stops being a tap -- a tap
    /// goes through to the canvas underneath (ROADMAP.md U3: since Move starts
    /// on its own for a selected body, its arrows sit on faces the next tap
    /// is often for -- the same fix Phase 6l made for the extrude arrow).
    private static let dragThreshold: CGFloat = 4

    struct DragStart {
        let value: Double
        let direction: CGVector
        let pointsPerMM: CGFloat
    }
    @State private var dragStart: DragStart?
    @State private var editing = false

    private static let standoff: CGFloat = 30
    private static let names = ["X", "Y", "Z"]
    private static let colors: [Color] = [.red, .green, .blue]

    private var value: Double {
        let o = model.moveOffset
        return [o.x, o.y, o.z][handle.axis]
    }

    var body: some View {
        let color = Self.colors[handle.axis]
        let angle = Angle(radians: Double(atan2(handle.screenDirection.dy, handle.screenDirection.dx)) + .pi / 2)
        let position = CGPoint(
            x: handle.screenPosition.x + handle.screenDirection.dx * Self.standoff,
            y: handle.screenPosition.y + handle.screenDirection.dy * Self.standoff)

        ZStack {
            Circle().fill(color)
            Image(systemName: "arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(angle)
        }
        .frame(width: 40, height: 40)
        .overlay(Circle().strokeBorder(.white.opacity(dragStart == nil ? 0.6 : 1), lineWidth: dragStart == nil ? 1 : 3))
        .shadow(radius: 3)
        .overlay(alignment: .bottom) {
            Button { editing = true } label: {
                Text("\(Self.names[handle.axis]) \(LengthUnit.current.formatFixed(value))")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(color.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .offset(y: 28)
            .popover(isPresented: $editing) {
                NumpadView(title: "\(Self.names[handle.axis]) offset", initial: LengthUnit.current.fromMM(value),
                           unit: LengthUnit.current.symbol) { typed in
                    let entered = LengthUnit.current.toMM(typed)
                    var o = model.moveOffset
                    switch handle.axis {
                    case 0: o.x = entered
                    case 1: o.y = entered
                    default: o.z = entered
                    }
                    model.setMoveOffset(o)
                }
                .presentationCompactAdaptation(.popover)
            }
        }
        .position(position)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { drag in
                    if dragStart == nil {
                        guard hypot(drag.translation.width, drag.translation.height) > Self.dragThreshold else { return }
                        dragStart = DragStart(value: value, direction: handle.screenDirection,
                                              pointsPerMM: max(handle.pointsPerMM, 0.2))
                        model.beginMoveDrag()
                    }
                    guard let start = dragStart else { return }
                    let along = drag.translation.width * start.direction.dx + drag.translation.height * start.direction.dy
                    let mm = Double(along / start.pointsPerMM)
                    // How fast the finger is going decides whether it snaps (U8).
                    let speed = Double(hypot(drag.velocity.width, drag.velocity.height))
                    model.updateMoveDrag(axis: handle.axis, value: ((start.value + mm) * 10).rounded() / 10,
                                         speed: speed, pointsPerMM: Double(start.pointsPerMM))
                }
                .onEnded { _ in
                    guard dragStart != nil else {
                        unprojector.tap?(position) // never moved: a tap on what's underneath
                        return
                    }
                    model.endMoveDrag()
                    dragStart = nil
                }
        )
    }
}

/// The Move gizmo's projected rotation rings (ROADMAP.md Phase U8).
final class RotateRingOverlay: ObservableObject {
    @Published var rings: [Renderer.ProjectedRing] = []
}

struct RotateRingLayer: View {
    @ObservedObject var overlay: RotateRingOverlay
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    var body: some View {
        if model.moveToolActive, model.moveTargetDescription != nil {
            ForEach(overlay.rings) { ring in
                RotateKnobView(ring: ring, model: model, unprojector: unprojector)
            }
        }
    }
}

/// A rotation ring's knob: drag it round the ring to turn the body about that
/// axis through the pivot, in 15 degree steps -- dragging slowly holds the
/// steps off (⚠ prototype). The angle so far reads next to it. The rings
/// themselves are drawn by the renderer (`AppModel.gizmoLines`).
struct RotateKnobView: View {
    let ring: Renderer.ProjectedRing
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    private struct DragState {
        let knob: CGPoint
        let centre: CGPoint
        let facing: CGFloat
        var lastAngle: Double
        var turned: Double = 0
    }
    @State private var drag: DragState?
    @State private var applied: Double = 0

    private static let dragThreshold: CGFloat = 4
    private static let colors: [Color] = [.red, .green, .blue]
    private static let names = ["x", "y", "z"]

    var body: some View {
        ZStack {
            Circle().fill(Self.colors[ring.axis])
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 34, height: 34)
        .overlay(Circle().strokeBorder(.white.opacity(drag == nil ? 0.6 : 1), lineWidth: drag == nil ? 1 : 3))
        .shadow(radius: 3)
        .overlay(alignment: .bottom) {
            if drag != nil {
                Text(String(format: "%.0f°", applied))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(Self.colors[ring.axis].opacity(0.7)))
                    .fixedSize()
                    .offset(y: 30)
            }
        }
        .contentShape(Circle())
        .accessibilityIdentifier("rotateKnob.\(Self.names[ring.axis])")
        .position(ring.knob)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if drag == nil {
                        guard hypot(value.translation.width, value.translation.height) > Self.dragThreshold else { return }
                        drag = DragState(knob: ring.knob, centre: ring.centre, facing: ring.facing,
                                         lastAngle: Self.angle(of: ring.knob, around: ring.centre))
                        applied = 0
                        model.beginRotateDrag()
                    }
                    guard var state = drag else { return }
                    let p = CGPoint(x: state.knob.x + value.translation.width, y: state.knob.y + value.translation.height)
                    let a = Self.angle(of: p, around: state.centre)
                    var step = a - state.lastAngle
                    while step > .pi { step -= 2 * .pi }
                    while step < -.pi { step += 2 * .pi }
                    state.turned += step
                    state.lastAngle = a
                    drag = state
                    // Screen y points down: a turn that looks anticlockwise
                    // reads as a negative screen angle, and is positive about
                    // an axis pointing at the viewer.
                    let degrees = -Double(state.facing) * state.turned * 180 / .pi
                    let speed = Double(hypot(value.velocity.width, value.velocity.height))
                    applied = model.updateRotateDrag(axis: ring.axis, degrees: degrees,
                                                     holdOff: speed < AppModel.moveSnapHoldOffSpeed)
                }
                .onEnded { _ in
                    guard drag != nil else {
                        unprojector.tap?(ring.knob) // never moved: a tap on what's underneath
                        return
                    }
                    model.endRotateDrag()
                    drag = nil
                }
        )
    }

    private static func angle(of p: CGPoint, around c: CGPoint) -> Double {
        atan2(Double(p.y - c.y), Double(p.x - c.x))
    }
}

// MARK: - Move pivot knob (ROADMAP.md Phase U12)

struct PivotKnobLayer: View {
    @ObservedObject var overlay: PivotOverlay
    @ObservedObject var model: AppModel
    let unprojector: SketchPlaneUnprojector

    var body: some View {
        if model.moveToolActive, model.moveBody != nil, !model.pickingMovePivot, let point = overlay.point {
            PivotKnobView(point: point, model: model, unprojector: unprojector)
        }
    }
}

/// The Move pivot as a knob (UI design doc SS7: "a move/rotate manipulator
/// with a movable center"): drag it about in the plane facing the camera;
/// within a finger's width of a vertex or an edge's middle -- on any body,
/// its own included -- it snaps there. U8 could only pick the pivot by
/// tapping a face or an edge after "Pick Pivot".
struct PivotKnobView: View {
    let point: CGPoint
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    private struct DragState {
        let start: CGPoint
        let pivot: SIMD3<Float>
        let normal: SIMD3<Float>
        let targets: [(world: SIMD3<Float>, screen: CGPoint)]
    }
    @State private var drag: DragState?
    @State private var snapped = false

    private static let dragThreshold: CGFloat = 4
    private static let snapPoints: CGFloat = 14

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.92))
            Circle().strokeBorder(snapped ? Color.pink : Color.black.opacity(0.55), lineWidth: snapped ? 3 : 1.5)
            Image(systemName: "scope").font(.system(size: 13, weight: .bold)).foregroundStyle(.black.opacity(0.7))
        }
        .frame(width: 30, height: 30)
        .shadow(radius: 2)
        .contentShape(Circle())
        .accessibilityIdentifier("move.pivotKnob")
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if drag == nil {
                        guard hypot(value.translation.width, value.translation.height) > Self.dragThreshold,
                              let pivot = model.movePivotWorld.map({ model.f($0) }),
                              let ray = unprojector.ray?(point) else { return }
                        let targets = model.pivotSnapTargets.compactMap { world in
                            unprojector.project?(world).map { (world, $0) }
                        }
                        drag = DragState(start: point, pivot: pivot, normal: simd_normalize(ray.direction), targets: targets)
                    }
                    guard let state = drag else { return }
                    let s = CGPoint(x: state.start.x + value.translation.width, y: state.start.y + value.translation.height)
                    if let near = state.targets.min(by: { hypot($0.screen.x - s.x, $0.screen.y - s.y) < hypot($1.screen.x - s.x, $1.screen.y - s.y) }),
                       hypot(near.screen.x - s.x, near.screen.y - s.y) <= Self.snapPoints {
                        snapped = true
                        model.setMovePivot(world: Point3(x: Double(near.world.x), y: Double(near.world.y), z: Double(near.world.z)))
                        return
                    }
                    snapped = false
                    guard let ray = unprojector.ray?(s) else { return }
                    let denom = simd_dot(ray.direction, state.normal)
                    guard abs(denom) > 1e-6 else { return }
                    let t = simd_dot(state.pivot - ray.origin, state.normal) / denom
                    let w = ray.origin + ray.direction * t
                    model.setMovePivot(world: Point3(x: Double(w.x), y: Double(w.y), z: Double(w.z)))
                }
                .onEnded { _ in
                    guard drag != nil else {
                        unprojector.tap?(point) // never moved: a tap on what's underneath
                        return
                    }
                    drag = nil
                    snapped = false
                }
        )
    }
}

final class MeasureLabelOverlay: ObservableObject {
    @Published var labels: [Renderer.ProjectedMeasureLabel] = []
}

struct MeasureLabelLayer: View {
    @ObservedObject var overlay: MeasureLabelOverlay
    let model: AppModel

    var body: some View {
        ForEach(overlay.labels) { label in
            MeasureLabelView(label: label, model: model)
        }
    }
}

/// A 3D measurement's value. Orange (between bodies): tap to type a new
/// distance, which moves the second body. Teal with a lock (same body): fixed.
struct MeasureLabelView: View {
    let label: Renderer.ProjectedMeasureLabel
    let model: AppModel
    @State private var editing = false

    var body: some View {
        let color: Color = label.editable ? .orange : .teal
        Button {
            if label.editable { editing = true }
        } label: {
            HStack(spacing: 3) {
                if !label.editable { Image(systemName: "lock.fill").font(.system(size: 8)) }
                Text(label.text).font(.caption.monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.background, in: Capsule())
            .overlay(Capsule().strokeBorder(color, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .position(label.screenPosition)
        .popover(isPresented: $editing) {
            NumpadView(title: "Distance", initial: Double(label.text) ?? 0, unit: LengthUnit.current.symbol) { typed in
                let entered = LengthUnit.current.toMM(typed)
                model.setMeasurement(label.id, to: entered)
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - Constraint glyphs (ROADMAP.md Phase U4)

final class GlyphOverlay: ObservableObject {
    @Published var glyphs: [Renderer.ProjectedGlyph] = []
}

struct GlyphLayer: View {
    @ObservedObject var overlay: GlyphOverlay
    @ObservedObject var model: AppModel

    var body: some View {
        ForEach(overlay.glyphs) { glyph in
            let selected = glyph.constraint.map { model.selection.constraints.contains($0) } ?? false
            Button {
                if let id = glyph.constraint { model.selectConstraint(id) }
            } label: {
                // Red: it fought the edit that was just refused (HANDOFF 6.6.2).
                let tint = glyph.conflicting ? Color.red : Color.accentColor
                Text(glyph.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 22, height: 22)
                    .foregroundStyle(selected ? Color.white : tint)
                    .background(selected ? tint : Color(uiColor: .systemBackground),
                                in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tint.opacity(glyph.conflicting ? 1 : 0.6),
                                                                            lineWidth: glyph.conflicting ? 2 : 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(glyph.faint ? 0.45 : 1)
            .position(glyph.screenPosition)
            // Faint (inferred) glyphs, and every glyph while drawing, let the
            // stroke through.
            .allowsHitTesting(!glyph.faint && model.toolMode == .none)
            .accessibilityLabel(glyph.conflicting ? "Constraint \(glyph.symbol), conflicting" : "Constraint \(glyph.symbol)")
            .accessibilityIdentifier(glyph.faint ? "glyph.inferred" : "glyph")
        }
    }
}

private struct CanvasChromeInsetsKey: EnvironmentKey {
    static let defaultValue = EdgeInsets(top: 60, leading: 130, bottom: 60, trailing: 80)
}

extension EnvironmentValues {
    /// How much of each edge of the full-screen canvas the chrome covers
    /// (rail, top bar, view controls, the iPhone tool sheet) -- a drag glyph
    /// placed there would be under it and untouchable.
    var canvasChromeInsets: EdgeInsets {
        get { self[CanvasChromeInsetsKey.self] }
        set { self[CanvasChromeInsetsKey.self] = newValue }
    }
}
