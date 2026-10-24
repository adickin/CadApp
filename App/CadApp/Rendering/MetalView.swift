import SwiftUI
import MetalKit
import CadKernel

/// SwiftUI wrapper around MTKView. Camera is finger-only per
/// cad-app-design.md SS7.1 ("Pencil draws and selects. Fingers move the
/// camera. Never both.") -- one-finger drag orbits, two-finger drag pans,
/// pinch zooms, enforced by excluding Pencil touches from the camera
/// gesture recognizers (`gestureRecognizer(_:shouldReceive:)` below).
///
/// Phase 3 (ROADMAP.md) added picking: a one-finger tap selects a face/edge,
/// and (on iPads where a Pencil supports it) `UIHoverGestureRecognizer`
/// drives the hover highlight from SS7.3. Both go through the same
/// `Renderer.pick(at:viewSize:)` ID-buffer read.
///
/// Phase 4 adds SS7.2's raw-`UITouch` Pencil plumbing (`coalescedTouches`,
/// `preciseLocation(in:)`, touch-type-based finger-vs-Pencil routing) via
/// `SketchCapableMTKView`'s touches* overrides, and SS7.6's finger-only
/// fallback: while a sketch tool is active, one-finger drag draws/selects
/// instead of orbiting (the `orbit` pan recognizer is disabled), and a new
/// two-finger `UIRotationGestureRecognizer` takes over orbit so camera
/// navigation stays available mid-sketch. `predictedTouches` (SS7.2's
/// latency-hiding) isn't used yet -- v1 commits strokes on lift rather than
/// rendering a predicted ink trail, so there's nothing for it to feed; see
/// ROADMAP.md's Phase 4 follow-ups.
struct MetalView: UIViewRepresentable {
    var mesh: Mesh?
    var edges: EdgePolylines?
    var sketchPolylines: [[SIMD3<Float>]]
    var sketchDimensionLabels: [SketchDimensionLabel]
    var sketchDimensionLines: [[SIMD3<Float>]]
    /// The selected region's boundary (ROADMAP.md Phase 6a), highlighted so
    /// it's obvious which face an extrude would consume.
    var sketchSelectedRegionOutline: [SIMD3<Float>]?
    var sketchSnapHighlight: [SIMD3<Float>]?
    /// Every draggable sketch point's current position (ROADMAP.md Phase
    /// 5e), for `Coordinator`'s grab-a-point hit-test -- plain, like
    /// `sketchDatum`, not `@Published`-driven.
    var activeSketchPointPositions: [SketchPointID: Point2]
    /// Every line entity's current dimension-line endpoints (ROADMAP.md
    /// Phase 5g), for `Coordinator`'s grab-a-dimension hit-test -- same
    /// plain, non-`@Published` shape as the point positions above.
    var activeDimensionLinePositions: [SketchEntityID: DimensionLineSegment]
    var toolMode: ToolMode
    var sketchDatum: Datum?
    var onPick: ((PickResult?) -> Void)?
    var onCameraDistanceChanged: ((Float) -> Void)?
    var onSketchTouchBegan: ((Point2, SketchGrabTarget?) -> Void)?
    var onSketchTouchMoved: ((Point2) -> Void)?
    var onSketchTouchEnded: ((Point2) -> Void)?
    var onSketchTouchCancelled: (() -> Void)?
    /// A plain Select-mode tap on the sketch plane (ROADMAP.md Phase 6a) --
    /// drives region selection; see `Coordinator.handleTap`.
    var onSketchTapped: ((Point2) -> Void)?
    /// How many sketch-plane mm one screen point covers, reported on every
    /// sketch touch/tap so snap and hit radii stay finger-sized at any zoom.
    var onSketchScaleChanged: ((Double) -> Void)?
    /// Whether a sketch-plane point is on the current selection's body --
    /// what lets a one-finger drag from the selection move it (instead of
    /// orbiting). `radius` is the finger-sized hit distance in mm.
    var selectionHitTest: ((Point2, Double) -> Bool)?
    var onLabelsProjected: (([Renderer.ProjectedLabel]) -> Void)?
    /// The selected extrusion's drag arrow (ROADMAP.md Phase 6e).
    var extrudeHandle: AppModel.ExtrudeHandleGeometry?
    var onHandleProjected: ((Renderer.ProjectedHandle?) -> Void)?
    var measurementLines: [AppModel.MeasureLine] = []
    var measureLabels: [AppModel.MeasureLabelGeometry] = []
    var onMeasureLabelsProjected: (([Renderer.ProjectedMeasureLabel]) -> Void)?
    var moveHandles: [AppModel.MoveHandleGeometry] = []
    var onMoveHandlesProjected: (([Renderer.ProjectedMoveHandle]) -> Void)?
    /// Written by `updateUIView` with a screen-to-sketch-plane unprojection
    /// query (ROADMAP.md Phase 5h) -- lets `ContentView`'s dimension-label
    /// drag gesture (a plain SwiftUI overlay, never a raw touch) reuse the
    /// exact same unprojection raw touches already get, rather than a
    /// second, approximate implementation.
    var unprojector: SketchPlaneUnprojector

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("MetalView: no Metal device available")
        }
        let view = SketchCapableMTKView(frame: .zero, device: device)
        view.coordinator = context.coordinator
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearDepth = 1.0
        view.preferredFramesPerSecond = 60

        let renderer = Renderer(device: device)
        context.coordinator.renderer = renderer
        context.coordinator.view = view
        view.delegate = renderer

        let orbit = UIPanGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleOrbit(_:)))
        orbit.maximumNumberOfTouches = 1
        orbit.delegate = context.coordinator
        view.addGestureRecognizer(orbit)
        context.coordinator.orbitRecognizer = orbit

        let pan = UIPanGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = context.coordinator
        view.addGestureRecognizer(pinch)

        // SS7.6: while a tool is active, one-finger drag draws instead of
        // orbiting -- this two-finger twist takes over orbit instead, so
        // navigation stays reachable mid-sketch without picking up the
        // Pencil.
        let rotation = UIRotationGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleRotation(_:)))
        rotation.delegate = context.coordinator
        rotation.isEnabled = false
        view.addGestureRecognizer(rotation)
        context.coordinator.rotationRecognizer = rotation

        let tap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTapsRequired = 1
        view.addGestureRecognizer(tap)
        context.coordinator.tapRecognizer = tap

        // Pencil (and pointer) hover -- iPadOS only, silently does nothing
        // on hardware/OS combinations without it. Renderer.setHighlight
        // gives immediate visual feedback (SS7.3: "highlight the snap
        // target before the tip lands").
        let hover = UIHoverGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleHover(_:)))
        view.addGestureRecognizer(hover)

        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        // ROADMAP.md Phase 5j: written into a plain reference box, *not*
        // handed back through a closure that assigns to `@State`. The Phase
        // 5h version did the latter from inside `makeUIView` -- i.e. during
        // SwiftUI's own view update, where a state write is undefined and in
        // practice gets dropped -- so `ContentView`'s unprojection stayed nil
        // for the whole session and every label drag silently no-op'd.
        // Writing a non-`@Published` property on a plain class here is safe:
        // it invalidates nothing, and the box is read at gesture time.
        unprojector.unproject = { [weak coordinator = context.coordinator] location in
            coordinator?.unprojectToSketchPlane(at: location)
        }
        unprojector.tap = { [weak coordinator = context.coordinator] location in
            coordinator?.tap(at: location)
        }
        context.coordinator.onPick = onPick
        context.coordinator.renderer?.onDistanceChanged = onCameraDistanceChanged
        context.coordinator.toolMode = toolMode
        if context.coordinator.sketchDatum != sketchDatum, sketchDatum != nil {
            let view = uiView
            // A newly opened sketch needs its scale before the first touch --
            // its dimensions are laid out from it (ROADMAP.md Phase 6l).
            // Deferred: reporting publishes model changes, not allowed
            // mid-view-update.
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                coordinator?.reportScale(in: view)
            }
        }
        context.coordinator.sketchDatum = sketchDatum
        context.coordinator.activeSketchPointPositions = activeSketchPointPositions
        context.coordinator.activeDimensionLinePositions = activeDimensionLinePositions
        context.coordinator.onSketchTouchBegan = onSketchTouchBegan
        context.coordinator.onSketchTouchMoved = onSketchTouchMoved
        context.coordinator.onSketchTouchEnded = onSketchTouchEnded
        context.coordinator.onSketchTouchCancelled = onSketchTouchCancelled
        context.coordinator.onSketchTapped = onSketchTapped
        context.coordinator.onSketchScaleChanged = onSketchScaleChanged
        context.coordinator.selectionHitTest = selectionHitTest
        context.coordinator.renderer?.sketchDimensionLabels = sketchDimensionLabels
        context.coordinator.renderer?.onLabelsProjected = onLabelsProjected
        context.coordinator.renderer?.extrudeHandle = extrudeHandle
        context.coordinator.renderer?.onHandleProjected = onHandleProjected
        context.coordinator.renderer?.update(measurementLines: measurementLines)
        context.coordinator.renderer?.measureLabels = measureLabels
        context.coordinator.renderer?.onMeasureLabelsProjected = onMeasureLabelsProjected
        context.coordinator.renderer?.moveHandles = moveHandles
        context.coordinator.renderer?.onMoveHandlesProjected = onMoveHandlesProjected

        // SS7.6's one narrow branch point: which gesture drives which
        // camera method flips here, everything else about `Camera` is
        // untouched.
        let toolActive = toolMode != .none
        context.coordinator.orbitRecognizer?.isEnabled = !toolActive
        context.coordinator.rotationRecognizer?.isEnabled = toolActive
        // ROADMAP.md Phase 6l: with a draw tool armed the raw-touch stream
        // already reads a short touch as a tap (`sketchTouchEnded`'s
        // tap-vs-drag threshold), and a recognized tap cancels touches in the
        // view -- it was cancelling strokes outright (seen under XCUITest's
        // press-then-drag: the stroke began, then `touchesCancelled` with
        // this recognizer in state `.ended`).
        context.coordinator.tapRecognizer?.isEnabled = !toolActive

        // Always push an update, even when `mesh`/`edges` is nil -- ROADMAP.md
        // Phase 5 bug: `Renderer.update(mesh:)`/`update(edges:)` already
        // clear their GPU buffers on an *empty* Mesh/EdgePolylines, but this
        // used to skip calling them at all when AppModel published `nil`
        // (e.g. every feature deleted), leaving the last-drawn shape's
        // buffers on screen forever. `nil` here now only ever means "no
        // shape exists," never "evaluation failed" (SS8.1 failures keep the
        // last-good mesh/edges *values* in AppModel, not nil), so there's no
        // "don't clear a good shape" case being lost by always updating.
        context.coordinator.renderer?.update(mesh: mesh ?? .empty)
        context.coordinator.renderer?.update(edges: edges ?? .empty)
        context.coordinator.renderer?.update(sketchPolylines: sketchPolylines)
        context.coordinator.renderer?.update(sketchDimensionLines: sketchDimensionLines)
        context.coordinator.renderer?.update(sketchSnapHighlight: sketchSnapHighlight ?? [])
        context.coordinator.renderer?.update(sketchSelectedRegion: sketchSelectedRegionOutline ?? [])
        context.coordinator.renderer?.update(sketchDatum: sketchDatum)
        uiView.setNeedsDisplay(uiView.bounds)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var renderer: Renderer?
        weak var view: MTKView?
        var orbitRecognizer: UIPanGestureRecognizer?
        var rotationRecognizer: UIRotationGestureRecognizer?
        var tapRecognizer: UITapGestureRecognizer?

        var onPick: ((PickResult?) -> Void)?
        var toolMode: ToolMode = .none
        var sketchDatum: Datum?
        var activeSketchPointPositions: [SketchPointID: Point2] = [:]
        var activeDimensionLinePositions: [SketchEntityID: DimensionLineSegment] = [:]
        var onSketchTouchBegan: ((Point2, SketchGrabTarget?) -> Void)?
        var onSketchTouchMoved: ((Point2) -> Void)?
        var onSketchTouchEnded: ((Point2) -> Void)?
        var onSketchTouchCancelled: (() -> Void)?
        var onSketchTapped: ((Point2) -> Void)?
        var onSketchScaleChanged: ((Double) -> Void)?
        var selectionHitTest: ((Point2, Double) -> Bool)?

        /// Selection made by a tap, kept displayed while a hover isn't
        /// active over something else -- hover shows a live preview
        /// (SS7.3) but shouldn't stomp on what was actually committed.
        private var selected: PickResult?

        // MARK: Camera gestures (finger-only, SS7.1)

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard touch.type != .pencil else { return false }
            // ROADMAP.md Phase 5e (widened Phase 5g): a one-finger
            // touch-down on an existing sketch point or dimension, in
            // Select mode, must go to dragging instead of orbit --
            // rejecting it here (before `orbitRecognizer` ever begins
            // recognizing) is what lets `SketchCapableMTKView`'s raw-touch
            // stream claim it instead, the same way disabling
            // `orbitRecognizer` entirely already does while a draw tool is
            // armed (see that type's own doc comment).
            if gestureRecognizer === orbitRecognizer, toolMode == .none, let view,
               grabbableTarget(at: touch.location(in: view), in: view) != nil {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Two-finger pan/pinch/rotate should all be usable together,
            // same as any standard multitouch camera control.
            true
        }

        @objc func handleOrbit(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            renderer?.camera.orbit(
                deltaAzimuth: Float(translation.x) * 0.01,
                deltaElevation: Float(translation.y) * 0.01
            )
            gesture.setTranslation(.zero, in: view)
            cameraMoved(view)
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            let scale = (renderer?.camera.distance ?? 150) * 0.002
            renderer?.camera.pan(deltaX: Float(-translation.x) * scale, deltaY: Float(translation.y) * scale)
            gesture.setTranslation(.zero, in: view)
            cameraMoved(view)
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            renderer?.camera.zoom(factor: Float(gesture.scale))
            gesture.scale = 1
            if let view = gesture.view { cameraMoved(view) }
        }

        @objc func handleRotation(_ gesture: UIRotationGestureRecognizer) {
            renderer?.camera.orbit(deltaAzimuth: Float(gesture.rotation), deltaElevation: 0)
            gesture.rotation = 0
            if let view = gesture.view { cameraMoved(view) }
        }

        /// While sketching, the sketch-plane scale changes with the camera,
        /// and dimension annotations are sized from it (ROADMAP.md Phase 6l).
        private func cameraMoved(_ view: UIView) {
            if sketchDatum != nil, let view = view as? MTKView { reportScale(in: view) }
            view.setNeedsDisplay()
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            tap(at: gesture.location(in: view))
        }

        /// Everything a tap on the canvas does, at a view-coordinate point --
        /// also reached via `SketchPlaneUnprojector.tap` from SwiftUI overlays
        /// that sit on top of the canvas and would otherwise swallow it
        /// (ROADMAP.md Phase 6l: the extrude arrow).
        func tap(at location: CGPoint) {
            guard let view, let renderer else { return }

            // ROADMAP.md Phase 6a: while a sketch is open in Select mode,
            // a tap also means "select the region I tapped inside" (or
            // "deselect", tapping elsewhere). This is the only tap path that
            // reaches the App layer in Select mode -- the raw-touch stream
            // claims a touch there only when it lands on a grabbable point
            // or dimension -- so region selection has to hang off it.
            if toolMode == .none, sketchDatum != nil, let local = sketchPoint(at: location, in: view) {
                reportScale(in: view)
                onSketchTapped?(local)
            }

            let pick = renderer.pick(at: location, viewSize: view.bounds.size)
            selected = pick
            renderer.highlight = pick
            onPick?(pick)
            view.setNeedsDisplay()
        }

        @objc func handleHover(_ gesture: UIHoverGestureRecognizer) {
            guard let view = gesture.view, let renderer else { return }
            switch gesture.state {
            case .began, .changed:
                let pick = renderer.pick(at: gesture.location(in: view), viewSize: view.bounds.size)
                renderer.highlight = pick
            default:
                renderer.highlight = selected
            }
            view.setNeedsDisplay()
        }

        // MARK: Raw touch (SS7.2), called by SketchCapableMTKView

        /// Un-projects a view-coordinate point onto the active sketch's
        /// plane and expresses it in that plane's own local 2D coordinates
        /// -- nil if there's no active sketch or the ray is parallel to
        /// the plane (camera looking edge-on, effectively never happens
        /// with the turntable camera's clamped elevation).
        private func sketchPoint(at location: CGPoint, in view: MTKView) -> Point2? {
            guard let renderer, let sketchDatum else { return nil }
            let ray = renderer.unprojectRay(at: location, viewSize: view.bounds.size)
            let normal = sketchDatum.normal
            let planeOrigin = SIMD3<Float>(Float(sketchDatum.origin.x), Float(sketchDatum.origin.y), Float(sketchDatum.origin.z))
            let planeNormal = SIMD3<Float>(Float(normal.x), Float(normal.y), Float(normal.z))
            guard let world = MathUtils.intersectRayPlane(
                rayOrigin: ray.origin, rayDirection: ray.direction,
                planeOrigin: planeOrigin, planeNormal: planeNormal
            ) else { return nil }
            let worldPoint = Point3(x: Double(world.x), y: Double(world.y), z: Double(world.z))
            return sketchDatum.localCoordinates(of: worldPoint)
        }

        /// Public wrapper around `sketchPoint(at:in:)` for callers outside
        /// the raw-touch path (ROADMAP.md Phase 5h: `ContentView`'s
        /// dimension-label drag gesture, a plain SwiftUI overlay that never
        /// sees raw touches, needs the exact same screen-to-sketch-plane
        /// unprojection raw touches already get -- reusing it here avoids a
        /// second, approximate implementation).
        func unprojectToSketchPlane(at location: CGPoint) -> Point2? {
            guard let view else { return nil }
            return sketchPoint(at: location, in: view)
        }

        /// Sketch-plane mm per screen point, measured by unprojecting two
        /// points 20pt apart near the view centre.
        private func planeUnitsPerPoint(in view: MTKView) -> Double? {
            let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            guard let a = sketchPoint(at: c, in: view),
                  let b = sketchPoint(at: CGPoint(x: c.x + 20, y: c.y), in: view) else { return nil }
            let scale = a.distance(to: b) / 20
            return scale > 0 ? scale : nil
        }

        fileprivate func reportScale(in view: MTKView) {
            if let scale = planeUnitsPerPoint(in: view) { onSketchScaleChanged?(scale) }
        }

        /// Shortest distance from `p` to the segment `a`-`b` -- mirrors the
        /// private helper of the same shape in `AppModel.swift`, not shared
        /// across the module boundary since it's this small.
        private static func distance(from p: Point2, toSegment a: Point2, _ b: Point2) -> Double {
            let abx = b.x - a.x, aby = b.y - a.y
            let lengthSquared = abx * abx + aby * aby
            guard lengthSquared > 1e-12 else { return p.distance(to: a) }
            let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lengthSquared))
            return p.distance(to: Point2(x: a.x + abx * t, y: a.y + aby * t))
        }

        /// Nearest grabbable sketch point or dimension within grab radius
        /// of `location` (a view-coordinate point), or `nil` -- shared by
        /// `gestureRecognizer(_:shouldReceive:)` (deciding whether orbit
        /// should even consider this touch) and `SketchCapableMTKView`
        /// (deciding whether to start capturing it) so both agree on
        /// exactly the same touch (ROADMAP.md Phase 5e, widened Phase 5g).
        /// Points are checked first: an inline (unoffset) dimension is
        /// visually coincident with its entity, so without this ordering,
        /// grabbing an endpoint to drag it (Phase 5e) could ambiguously
        /// grab the dimension instead.
        func grabbableTarget(at location: CGPoint, in view: MTKView) -> SketchGrabTarget? {
            guard toolMode == .none, let local = sketchPoint(at: location, in: view) else { return nil }
            // Finger-sized on screen (~12pt) at any zoom, never tighter than
            // the old fixed radius.
            let radius = max(AppModel.entitySelectionRadius, 12 * (planeUnitsPerPoint(in: view) ?? 0))

            var bestPoint: (id: SketchPointID, distance: Double)?
            for (id, position) in activeSketchPointPositions {
                let d = local.distance(to: position)
                if d <= radius, bestPoint == nil || d < bestPoint!.distance {
                    bestPoint = (id, d)
                }
            }
            if let bestPoint { return .point(bestPoint.id) }

            var bestDimension: (id: SketchEntityID, distance: Double)?
            for (id, segment) in activeDimensionLinePositions {
                let d = Self.distance(from: local, toSegment: segment.a, segment.b)
                if d <= radius, bestDimension == nil || d < bestDimension!.distance {
                    bestDimension = (id, d)
                }
            }
            if let bestDimension { return .dimension(bestDimension.id) }

            // Last: the body of the current selection, so dragging a selected
            // line / shape moves it. Points and dimensions above win ties.
            if selectionHitTest?(local, radius) == true { return .selection }
            return nil
        }

        func sketchTouchBegan(_ touch: UITouch, in view: MTKView) {
            guard let point = sketchPoint(at: touch.preciseLocation(in: view), in: view) else { return }
            let grabbedTarget = grabbableTarget(at: touch.preciseLocation(in: view), in: view)
            reportScale(in: view)
            onSketchTouchBegan?(point, grabbedTarget)
            view.setNeedsDisplay()
        }

        func sketchTouchMoved(_ touch: UITouch, in view: MTKView, event: UIEvent?) {
            // SS7.2: coalescedTouches for full 240Hz stroke fidelity --
            // feed every coalesced sample through, not just the one
            // location touchesMoved itself reports.
            let samples = event?.coalescedTouches(for: touch) ?? [touch]
            for sample in samples {
                guard let point = sketchPoint(at: sample.preciseLocation(in: view), in: view) else { continue }
                onSketchTouchMoved?(point)
            }
            view.setNeedsDisplay()
        }

        func sketchTouchEnded(_ touch: UITouch, in view: MTKView) {
            guard let point = sketchPoint(at: touch.preciseLocation(in: view), in: view) else {
                onSketchTouchCancelled?()
                view.setNeedsDisplay()
                return
            }
            onSketchTouchEnded?(point)
            view.setNeedsDisplay()
        }

        func sketchTouchCancelled() {
            onSketchTouchCancelled?()
            view?.setNeedsDisplay()
        }
    }
}

/// Raw `UITouch` plumbing (SS7.2), separate from the `UIGestureRecognizer`s
/// above -- disabling `orbit` while a tool is active (see
/// `MetalView.updateUIView`) stops it from ever recognizing, but doesn't
/// stop UIKit from delivering raw touches to the view itself, so this and
/// the camera gestures never fight over the same one-finger touch. In
/// Select mode (`toolMode == .none`), `orbit` stays enabled instead --
/// ROADMAP.md Phase 5e's grab-a-point case (widened Phase 5g to also grab a
/// dimension) rejects the specific touch from `orbit` via
/// `gestureRecognizer(_:shouldReceive:)` (not a blanket disable), so this
/// view only claims a one-finger touch there when its own
/// `grabbableTarget(at:in:)` hit-test agrees the touch actually landed on a
/// draggable point or dimension -- everywhere else in Select mode, the
/// touch is left alone and `orbit` handles it normally.
///
/// Only one touch drives sketching at a time: a Pencil touch always wins
/// (SS7.1 -- Pencil draws/selects unconditionally when a tool is active);
/// otherwise the first finger touch, but only while it's the sole active
/// touch, so a second finger joining mid-stroke hands off to the two-finger
/// camera gestures instead of being misread as part of the stroke.
private final class SketchCapableMTKView: MTKView {
    weak var coordinator: MetalView.Coordinator?
    private var activeSketchTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let coordinator else { return }
        let toolActive = coordinator.toolMode != .none

        if activeSketchTouch == nil {
            if let pencilTouch = touches.first(where: { $0.type == .pencil }) {
                // Pencil behavior is unchanged by Phase 5e -- it only drives
                // sketching while a draw tool is armed, same as before;
                // point-dragging below is a finger/Select-mode-only addition,
                // mirroring how orbit itself is finger-only (SS7.1).
                if toolActive { activeSketchTouch = pencilTouch }
            } else if (event?.allTouches?.count ?? touches.count) == 1, let touch = touches.first {
                if toolActive {
                    activeSketchTouch = touch
                } else if coordinator.grabbableTarget(at: touch.location(in: self), in: self) != nil {
                    // ROADMAP.md Phase 5e/5g: Select mode, but this
                    // one-finger touch-down landed on an existing sketch
                    // point or dimension -- `gestureRecognizer(_:shouldReceive:)`
                    // already rejected it for `orbitRecognizer`, so claim it
                    // here instead of letting it fall through to nothing.
                    activeSketchTouch = touch
                }
            }
        }
        guard let activeSketchTouch, touches.contains(activeSketchTouch) else { return }
        coordinator.sketchTouchBegan(activeSketchTouch, in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard let coordinator, let activeSketchTouch, touches.contains(activeSketchTouch) else { return }
        coordinator.sketchTouchMoved(activeSketchTouch, in: self, event: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        guard let coordinator, let activeSketchTouch, touches.contains(activeSketchTouch) else { return }
        coordinator.sketchTouchEnded(activeSketchTouch, in: self)
        self.activeSketchTouch = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        guard let coordinator, let activeSketchTouch, touches.contains(activeSketchTouch) else { return }
        coordinator.sketchTouchCancelled()
        self.activeSketchTouch = nil
    }
}

/// A stable box holding "convert this screen point to a point on the active
/// sketch's plane" -- written by `MetalView.updateUIView`, read by
/// `ContentView`'s dimension-label drag gesture (ROADMAP.md Phase 5h,
/// re-plumbed 5j).
///
/// Deliberately a plain reference type rather than SwiftUI state: the
/// producer (`updateUIView`) runs *during* a view update, where writing
/// `@State` is undefined behavior and silently drops the value -- the
/// original Phase 5h bug. Nothing here needs to trigger a re-render either;
/// the consumer reads `unproject` lazily, inside a gesture callback, by
/// which time `updateUIView` has long since run. Held by `ContentView` in
/// `@State` purely so the same instance survives every body re-evaluation.
final class SketchPlaneUnprojector {
    /// `nil` only before the first `updateUIView` -- i.e. before the Metal
    /// view exists at all, when there's nothing on screen to drag anyway.
    var unproject: ((CGPoint) -> Point2?)?
    /// A tap on the canvas at a view-coordinate point, as if it had landed
    /// on the canvas itself (ROADMAP.md Phase 6l).
    var tap: ((CGPoint) -> Void)?
}
