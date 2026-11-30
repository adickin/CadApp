import SwiftUI
import MetalKit
import CadKernel

/// SwiftUI wrapper around MTKView. Camera is finger-only per
/// cad-app-design.md SS7.1 ("Pencil draws and selects. Fingers move the
/// camera. Never both.") -- one-finger drag orbits, two-finger drag pans,
/// pinch zooms, enforced by excluding Pencil touches from the camera
/// gesture recognizers (`gestureRecognizer(_:shouldReceive:)` below).
///
/// ROADMAP.md Phase U1: this view no longer decides what a gesture *means*.
/// Every recognizer and the raw-touch stream describe the gesture to
/// `IntentMapper` (CadKernel) under the current `InputPreset`, and carry out
/// the intent it returns -- which recognizers are enabled, which touches the
/// raw stream claims, and what a tap or double-tap does all follow from it.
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
    var sketchTextPolylines: [[SIMD3<Float>]]
    var sketchPreviewPolylines: [[SIMD3<Float>]]
    var sketchDimensionLabels: [SketchDimensionLabel]
    var sketchDimensionLines: [[SIMD3<Float>]]
    /// Everything selected in the sketch (ROADMAP.md Phase 6a's region, a
    /// list since U1), highlighted so it's obvious what a tool would act on.
    var sketchSelectionOutlines: [[SIMD3<Float>]]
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
    /// ROADMAP.md Phase U1: the input preset -- `IntentMapper`'s input
    /// besides the gesture itself (the twist setting went in U13).
    var inputPreset: InputPreset
    /// Bumped whenever the model's mesh or edges change: the renderer
    /// rebuilds their buffers only then (U13).
    var geometryRevision: Int
    /// The grid's spacing changed with the zoom (U13).
    var onGridStepChanged: ((Double) -> Void)?
    /// What's selected on the model, for the renderer's highlight.
    var selectionHighlight: SelectionHighlight
    /// A tap or double-tap on the canvas, with the intent it maps to.
    var onTap: ((CanvasTap) -> Void)?
    /// The first time a Pencil touches the canvas (the automatic preset
    /// switches to Touch + Pen).
    var onPencilSeen: (() -> Void)?
    /// The Pencil held still on the canvas (HANDOFF 6.7), and its double-tap.
    var onPencilHold: ((CanvasTap, CGPoint) -> Void)?
    var onPencilDoubleTap: (() -> Void)?
    var onCameraDistanceChanged: ((Float) -> Void)?
    var onSketchTouchBegan: ((Point2, SketchGrabTarget?) -> Void)?
    var onSketchTouchMoved: ((Point2) -> Void)?
    var onSketchTouchEnded: ((Point2) -> Void)?
    var onSketchTouchCancelled: (() -> Void)?
    /// What a tap at a sketch point would pick, outlined, for the Pencil's
    /// hover (nil point: hovering stopped).
    var sketchHoverOutline: ((Point2?) -> [[SIMD3<Float>]])?
    /// How many sketch-plane mm one screen point covers, reported on every
    /// sketch touch/tap so snap and hit radii stay finger-sized at any zoom.
    var onSketchScaleChanged: ((Double) -> Void)?
    /// How the sketch plane lies on screen where a touch landed (picking
    /// measures in screen points with it).
    var onSketchMetricChanged: ((SketchScreenMetric) -> Void)?
    /// The same at the middle of the view, as the camera moves.
    var onSketchViewMetricChanged: ((SketchScreenMetric) -> Void)?
    /// Whether a sketch-plane point is on the current selection's body --
    /// what lets a one-finger drag from the selection move it (instead of
    /// orbiting). `radius` is the finger-sized hit distance in mm.
    var selectionHitTest: ((Point2, Double) -> Bool)?
    var onLabelsProjected: (([Renderer.ProjectedLabel]) -> Void)?
    /// The drag glyphs (ROADMAP.md Phase 6e, U5, U8).
    var dragHandles: [AppModel.DragHandleGeometry] = []
    var onHandlesProjected: (([Renderer.ProjectedHandle]) -> Void)?
    /// The Move gizmo's rotation rings (ROADMAP.md Phase U8) and the lines
    /// drawn over the model with them (rings, pivot, snap guides).
    var rotateRings: [AppModel.RotateRingGeometry] = []
    var onRingsProjected: (([Renderer.ProjectedRing]) -> Void)?
    var gizmoLines: [AppModel.GizmoLine] = []
    /// The section view's cut (ROADMAP.md Phase U11), nil when off.
    var sectionPlane: SIMD4<Float>?
    /// Its true cut faces, and whether only they show (U12).
    var sectionCaps: SectionCaps?
    var sectionOnly = false
    var measurementLines: [AppModel.MeasureLine] = []
    var measureLabels: [AppModel.MeasureLabelGeometry] = []
    var onMeasureLabelsProjected: (([Renderer.ProjectedMeasureLabel]) -> Void)?
    var moveHandles: [AppModel.MoveHandleGeometry] = []
    var onMoveHandlesProjected: (([Renderer.ProjectedMoveHandle]) -> Void)?
    /// Construction planes to draw (ROADMAP.md Phase U2).
    var constructionPlanes: [(outline: [SIMD3<Float>], selected: Bool)] = []
    /// A world point to keep projected to the screen -- what the Smart menu
    /// and floating tool panel sit next to.
    var selectionAnchor: SIMD3<Float>?
    /// The Move pivot, kept projected for its drag knob (U12).
    var pivotPoint: SIMD3<Float>?
    var onPivotProjected: ((CGPoint?) -> Void)?
    var onSelectionAnchorProjected: ((CGPoint?) -> Void)?
    var sketchGlyphs: [SketchGlyph] = []
    var onGlyphsProjected: (([Renderer.ProjectedGlyph]) -> Void)?
    /// Written by `updateUIView` with a screen-to-sketch-plane unprojection
    /// query (ROADMAP.md Phase 5h) -- lets `ContentView`'s dimension-label
    /// drag gesture (a plain SwiftUI overlay, never a raw touch) reuse the
    /// exact same unprojection raw touches already get, rather than a
    /// second, approximate implementation.
    var unprojector: SketchPlaneUnprojector
    /// Box select (ROADMAP.md Phase U10 ⚠): the rectangle being dragged, for
    /// the overlay (nil when none), what a box can pick, and what it picked.
    var onBoxChanged: ((CGRect?) -> Void)?
    var boxCandidates: (() -> [(item: SelectionItem, points: [SIMD3<Float>])])?
    var onBoxSelect: (([SelectionItem]) -> Void)?
    /// View controls and "look at" (ROADMAP.md Phase U2/U4) reach the camera
    /// through this box, filled in by `updateUIView`.
    var cameraControl: CameraControl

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
        view.framebufferOnly = false // project thumbnails copy a frame out
        view.depthStencilPixelFormat = .depth32Float
        view.clearDepth = 1.0
        view.preferredFramesPerSecond = 60
        // Draws when something changed, not 60 times a second (HANDOFF
        // 6.2.5): every `setNeedsDisplay` here did nothing while the view ran
        // continuously, re-projecting every label, glyph and handle each
        // frame -- battery and heat with the model sitting still. Everything
        // that changes the picture asks: SwiftUI updates (`updateUIView`),
        // gestures, raw touches, hover, and a camera move in flight
        // (`Renderer.draw` asks for the next frame while it lasts).
        view.isPaused = true
        view.enableSetNeedsDisplay = true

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
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        context.coordinator.tapRecognizer = tap

        // ROADMAP.md Phase U1: double-tap (select upward / look at). The
        // single tap deliberately doesn't wait for it to fail -- that would
        // delay every selection by the double-tap interval -- so a double-tap
        // also delivers two single taps first; selecting upward and looking
        // at a face are both defined to work whatever those left selected.
        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = context.coordinator
        view.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTapRecognizer = doubleTap

        // ROADMAP.md Phase U10 ⚠: a finger's box select -- hold still, then
        // drag (a plain one-finger drag orbits). The Pencil's is in the raw
        // touch stream (`SketchCapableMTKView`).
        let boxPress = UILongPressGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleBoxPress(_:)))
        boxPress.minimumPressDuration = 0.45
        boxPress.allowableMovement = 10
        boxPress.delegate = context.coordinator
        view.addGestureRecognizer(boxPress)
        context.coordinator.boxPressRecognizer = boxPress

        // Pencil (and pointer) hover -- iPadOS only, silently does nothing
        // on hardware/OS combinations without it. Renderer.setHighlight
        // gives immediate visual feedback (SS7.3: "highlight the snap
        // target before the tip lands").
        let hover = UIHoverGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleHover(_:)))
        view.addGestureRecognizer(hover)

        // Apple Pencil 2's double-tap (HANDOFF 6.7): swap to the last pen.
        let pencil = UIPencilInteraction()
        pencil.delegate = context.coordinator
        view.addInteraction(pencil)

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
        unprojector.ray = { [weak coordinator = context.coordinator] location in
            guard let view = coordinator?.view, let renderer = coordinator?.renderer else { return nil }
            return renderer.unprojectRay(at: location, viewSize: view.bounds.size)
        }
        unprojector.project = { [weak coordinator = context.coordinator] point in
            guard let view = coordinator?.view, let renderer = coordinator?.renderer else { return nil }
            return renderer.project(point, viewSize: view.bounds.size)
        }
        unprojector.tap = { [weak coordinator = context.coordinator] location in
            coordinator?.tap(at: location, pointer: .finger, double: false)
        }
        cameraControl.perform = { [weak coordinator = context.coordinator, weak cameraControl] command in
            guard let coordinator, let cameraControl else { return }
            coordinator.perform(command, control: cameraControl)
        }
        cameraControl.snapshot = { [weak coordinator = context.coordinator] in coordinator?.renderer?.camera }
        cameraControl.capture = { [weak coordinator = context.coordinator] deliver in
            guard let coordinator, let renderer = coordinator.renderer, let view = coordinator.view else { return deliver(nil) }
            renderer.captureRequest = deliver
            view.setNeedsDisplay()
        }
        context.coordinator.onTap = onTap
        context.coordinator.onBoxChanged = onBoxChanged
        context.coordinator.boxCandidates = boxCandidates
        context.coordinator.onBoxSelect = onBoxSelect
        context.coordinator.onPencilSeen = onPencilSeen
        context.coordinator.onPencilHold = onPencilHold
        context.coordinator.onPencilDoubleTap = onPencilDoubleTap
        context.coordinator.inputPreset = inputPreset
        context.coordinator.renderer?.onGridStepChanged = onGridStepChanged
        context.coordinator.renderer?.sketchDatum = sketchDatum
        context.coordinator.renderer?.selectionHighlight = selectionHighlight
        context.coordinator.renderer?.update(constructionPlanes: constructionPlanes)
        context.coordinator.renderer?.selectionAnchor = selectionAnchor
        context.coordinator.renderer?.onSelectionAnchorProjected = onSelectionAnchorProjected
        context.coordinator.renderer?.pivotPoint = pivotPoint
        context.coordinator.renderer?.onPivotProjected = onPivotProjected
        context.coordinator.renderer?.sketchGlyphs = sketchGlyphs
        context.coordinator.renderer?.onGlyphsProjected = onGlyphsProjected
        context.coordinator.renderer?.onDistanceChanged = onCameraDistanceChanged
        if context.coordinator.renderer?.onCameraAnimationEnded == nil {
            let view = uiView
            context.coordinator.renderer?.onCameraAnimationEnded = { [weak coordinator = context.coordinator, weak view] in
                // Off the draw call: reporting publishes model changes.
                DispatchQueue.main.async {
                    guard let coordinator, let view, coordinator.sketchDatum != nil else { return }
                    coordinator.reportScale(in: view)
                }
            }
        }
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
        context.coordinator.sketchHoverOutline = sketchHoverOutline
        context.coordinator.onSketchScaleChanged = onSketchScaleChanged
        context.coordinator.onSketchMetricChanged = onSketchMetricChanged
        context.coordinator.onSketchViewMetricChanged = onSketchViewMetricChanged
        context.coordinator.selectionHitTest = selectionHitTest
        context.coordinator.renderer?.sketchDimensionLabels = sketchDimensionLabels
        context.coordinator.renderer?.onLabelsProjected = onLabelsProjected
        context.coordinator.renderer?.dragHandles = dragHandles
        context.coordinator.renderer?.onHandlesProjected = onHandlesProjected
        context.coordinator.renderer?.rotateRings = rotateRings
        context.coordinator.renderer?.onRingsProjected = onRingsProjected
        context.coordinator.renderer?.update(gizmoLines: gizmoLines)
        context.coordinator.renderer?.sectionPlane = sectionPlane
        context.coordinator.renderer?.sectionOnly = sectionOnly
        context.coordinator.renderer?.update(sectionCaps: sectionCaps)
        context.coordinator.renderer?.update(measurementLines: measurementLines)
        context.coordinator.renderer?.measureLabels = measureLabels
        context.coordinator.renderer?.onMeasureLabelsProjected = onMeasureLabelsProjected
        context.coordinator.renderer?.moveHandles = moveHandles
        context.coordinator.renderer?.onMoveHandlesProjected = onMoveHandlesProjected

        // Which recognizers are live follows from the intent layer: a
        // one-finger drag that the preset says draws (Finger-only, pen armed)
        // is left to the raw stream with orbit off, and the twist takes orbit
        // over when the preset or the setting says so. The tap recognizers
        // stay on; `shouldReceive` turns away the touches the raw stream owns.
        let intentContext = context.coordinator.intentContext(overHandle: false)
        context.coordinator.orbitRecognizer?.isEnabled =
            IntentMapper.oneFingerDragIsCamera(context: intentContext, preset: inputPreset)
        context.coordinator.rotationRecognizer?.isEnabled =
            IntentMapper.intent(for: .twist, context: intentContext, preset: inputPreset) == .orbit
        context.coordinator.boxPressRecognizer?.isEnabled =
            IntentMapper.intent(for: .longPressDrag(.finger), context: intentContext, preset: inputPreset) == .boxSelect

        // Gated on `geometryRevision` (U13) -- this used to rebuild the whole
        // model's buffers on every SwiftUI update. Still called with nil
        // mesh/edges (a revision bump that empties them) -- ROADMAP.md
        // Phase 5 bug: `Renderer.update(mesh:)`/`update(edges:)` already
        // clear their GPU buffers on an *empty* Mesh/EdgePolylines, but this
        // used to skip calling them at all when AppModel published `nil`
        // (e.g. every feature deleted), leaving the last-drawn shape's
        // buffers on screen forever. `nil` here now only ever means "no
        // shape exists," never "evaluation failed" (SS8.1 failures keep the
        // last-good mesh/edges *values* in AppModel, not nil), so there's no
        // "don't clear a good shape" case being lost by always updating.
        context.coordinator.renderer?.update(mesh: mesh ?? .empty, edges: edges ?? .empty, revision: geometryRevision)
        context.coordinator.renderer?.update(sketchPolylines: sketchPolylines)
        context.coordinator.renderer?.update(sketchText: sketchTextPolylines)
        context.coordinator.renderer?.update(sketchPreview: sketchPreviewPolylines)
        context.coordinator.renderer?.update(sketchDimensionLines: sketchDimensionLines)
        context.coordinator.renderer?.update(sketchSnapHighlight: sketchSnapHighlight ?? [])
        context.coordinator.renderer?.update(sketchSelection: sketchSelectionOutlines)
        if sketchDatum == nil { context.coordinator.renderer?.update(sketchHover: []) } // the sketch closed under the Pencil
        uiView.setNeedsDisplay(uiView.bounds)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
        var renderer: Renderer?
        weak var view: MTKView?
        var orbitRecognizer: UIPanGestureRecognizer?
        var rotationRecognizer: UIRotationGestureRecognizer?
        var tapRecognizer: UITapGestureRecognizer?
        var doubleTapRecognizer: UITapGestureRecognizer?
        var boxPressRecognizer: UILongPressGestureRecognizer?
        var onBoxChanged: ((CGRect?) -> Void)?
        var boxCandidates: (() -> [(item: SelectionItem, points: [SIMD3<Float>])])?
        var onBoxSelect: (([SelectionItem]) -> Void)?
        /// Where the box drag in flight started, view coordinates.
        private var boxStart: CGPoint?

        var onTap: ((CanvasTap) -> Void)?
        var onPencilSeen: (() -> Void)?
        var onPencilHold: ((CanvasTap, CGPoint) -> Void)?
        var onPencilDoubleTap: (() -> Void)?
        /// When a Pencil hold last fired: its touch's lift isn't also a tap.
        var lastPencilHold: CFTimeInterval = 0

        /// HANDOFF 6.7: honours the system setting -- only "Switch between
        /// current tool and last used" swaps pens (the others are for other apps' tools).
        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            guard UIPencilInteraction.preferredTapAction == .switchPrevious else { return }
            onPencilDoubleTap?()
        }

        /// How long the Pencil must rest, and how far it may wander, to be a hold.
        static let pencilHoldDuration: TimeInterval = 0.5
        static let pencilHoldAllowance: CGFloat = 6

        /// The Pencil held still at `location`: what a tap there reports,
        /// handed to the hold instead.
        func pencilHeld(at location: CGPoint) {
            guard let tap = canvasTap(at: location, pointer: .pencil, double: false) else { return }
            lastPencilHold = CACurrentMediaTime()
            onPencilHold?(tap, location)
            view?.setNeedsDisplay()
        }
        var inputPreset: InputPreset = .fingerOnly
        /// Pointer kind of the touch a tap recognizer last accepted.
        private var lastTapPointer: PointerKind = .finger
        /// When the last double-tap fired. Its second single tap can arrive
        /// just *after* it (the recognizers' order isn't fixed) and would undo
        /// what the double-tap selected, so single taps right after are dropped.
        private var lastDoubleTap: CFTimeInterval = 0
        var toolMode: ToolMode = .none
        var sketchDatum: Datum?
        var activeSketchPointPositions: [SketchPointID: Point2] = [:]
        var activeDimensionLinePositions: [SketchEntityID: DimensionLineSegment] = [:]
        var onSketchTouchBegan: ((Point2, SketchGrabTarget?) -> Void)?
        var onSketchTouchMoved: ((Point2) -> Void)?
        var onSketchTouchEnded: ((Point2) -> Void)?
        var onSketchTouchCancelled: (() -> Void)?
        var sketchHoverOutline: ((Point2?) -> [[SIMD3<Float>]])?
        var onSketchScaleChanged: ((Double) -> Void)?
        var onSketchMetricChanged: ((SketchScreenMetric) -> Void)?
        var onSketchViewMetricChanged: ((SketchScreenMetric) -> Void)?
        var selectionHitTest: ((Point2, Double) -> Bool)?

        // MARK: Intents (ROADMAP.md Phase U1)

        func intentContext(overHandle: Bool) -> IntentContext {
            IntentContext(drawToolArmed: sketchDatum != nil && toolMode != .none,
                          overHandle: overHandle)
        }

        static func pointer(of touch: UITouch) -> PointerKind {
            touch.type == .pencil ? .pencil : .finger
        }

        /// Whether the raw-touch stream takes this touch: the preset says a
        /// drag starting here draws, or it landed on something grabbable.
        func rawStreamClaims(_ touch: UITouch, touchCount: Int, in view: MTKView) -> Bool {
            rawStreamClaims(at: touch.location(in: view), pointer: Self.pointer(of: touch), touchCount: touchCount, in: view)
        }

        /// The same, for a touch at a view point (the app tests' simulated touches go through here too).
        func rawStreamClaims(at location: CGPoint, pointer: PointerKind, touchCount: Int, in view: MTKView) -> Bool {
            guard pointer == .pencil || touchCount == 1 else { return false }
            let over = grabbableTarget(at: location, in: view) != nil
            let intent = IntentMapper.intent(
                for: .drag(pointer, touches: 1), context: intentContext(overHandle: over), preset: inputPreset)
            return intent == .drawStroke || intent == .dragHandle
        }

        // MARK: Camera gestures (finger-only, SS7.1)

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let pointer = Self.pointer(of: touch)
            if pointer == .pencil { onPencilSeen?() }
            guard let view else { return false }
            if gestureRecognizer === tapRecognizer || gestureRecognizer === doubleTapRecognizer {
                // A touch the raw stream draws with or drags reads its own
                // taps (`sketchTouchEnded`'s tap-vs-drag threshold); a
                // recognized tap would also cancel its touches in the view,
                // which cut strokes off outright (ROADMAP.md Phase 6l).
                if rawStreamClaims(touch, touchCount: 1, in: view) { return false }
                lastTapPointer = pointer
                return true
            }
            // Fingers navigate (SS7.1, doc SS2): camera gestures never see the pen.
            guard pointer == .finger else { return false }
            if gestureRecognizer === boxPressRecognizer {
                // Not on something the raw stream grabs (a point, a handle).
                return !rawStreamClaims(touch, touchCount: 1, in: view)
            }
            if gestureRecognizer === orbitRecognizer {
                // A one-finger touch-down on a sketch point, dimension or the
                // selection drags it instead (Phase 5e/5g) -- rejecting it
                // here, before orbit begins, is what lets the raw stream claim it.
                let over = grabbableTarget(at: touch.location(in: view), in: view) != nil
                return IntentMapper.intent(for: .drag(.finger, touches: 1),
                                           context: intentContext(overHandle: over), preset: inputPreset) == .orbit
            }
            return true
        }

        /// Orbit doesn't start under a box drag that has.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === orbitRecognizer, let box = boxPressRecognizer {
                return box.state != .began && box.state != .changed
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

        // MARK: View controls (ROADMAP.md Phase U2)

        func perform(_ command: CameraCommand, control: CameraControl) {
            guard let view, let renderer else { return }
            let aspect = Float(view.bounds.width / max(view.bounds.height, 1))
            let current = renderer.camera
            func framed(_ bounds: SceneBounds?, azimuth: Float, elevation: Float) -> Camera {
                let sphere = bounds.map { ViewMath.boundingSphere(min: $0.min, max: $0.max) }
                let center = sphere.map { SIMD3<Float>(Float($0.center.x), Float($0.center.y), Float($0.center.z)) } ?? current.target
                let radius = sphere.map { Float($0.radius) } ?? Float(ViewMath.boundingSphere(min: .zero, max: Point3(x: 40, y: 30, z: 20)).radius)
                return Camera.framing(center: center, radius: radius, azimuth: azimuth, elevation: elevation,
                                      aspect: aspect, orthographic: current.isOrthographic)
            }
            switch command {
            case .standard(let standard, let bounds):
                let a = standard.angles
                renderer.animateCamera(to: framed(bounds, azimuth: Float(a.azimuth), elevation: Float(a.elevation)))
            case .fit(let bounds):
                renderer.animateCamera(to: framed(bounds, azimuth: current.azimuth, elevation: current.elevation),
                                       duration: 0.25)
            case .setOrthographic(let orthographic):
                renderer.cancelCameraAnimation()
                renderer.camera.isOrthographic = orthographic
                control.isOrthographic = orthographic
            case .restore(let saved):
                var destination = saved
                destination.isOrthographic = saved.isOrthographic
                renderer.animateCamera(to: destination)
                control.isOrthographic = saved.isOrthographic
            case .lookAt(let point, let normal, let radius, let azimuthIfVertical):
                let a = ViewMath.anglesLooking(along: normal, currentAzimuth: azimuthIfVertical ?? Double(current.azimuth))
                var destination = Camera.framing(
                    center: SIMD3<Float>(Float(point.x), Float(point.y), Float(point.z)), radius: Float(radius),
                    azimuth: Float(a.azimuth), elevation: Float(a.elevation), aspect: aspect, orthographic: current.isOrthographic)
                // Never zoom *out* just to look at a face: keep the closer view.
                destination.distance = min(destination.distance, current.distance)
                renderer.animateCamera(to: destination)
            }
            view.setNeedsDisplay()
        }

        @objc func handleOrbit(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            renderer?.cancelCameraAnimation()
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
            renderer?.cancelCameraAnimation()
            let translation = gesture.translation(in: view)
            let scale = (renderer?.camera.distance ?? 150) * 0.002
            renderer?.camera.pan(deltaX: Float(-translation.x) * scale, deltaY: Float(translation.y) * scale)
            gesture.setTranslation(.zero, in: view)
            cameraMoved(view)
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            renderer?.cancelCameraAnimation()
            renderer?.camera.zoom(factor: Float(gesture.scale))
            gesture.scale = 1
            if let view = gesture.view { cameraMoved(view) }
        }

        @objc func handleRotation(_ gesture: UIRotationGestureRecognizer) {
            renderer?.cancelCameraAnimation()
            // Negated (Adam, U13 on device): the model now turns the way the
            // fingers twist, like turning a part on a table.
            renderer?.camera.orbit(deltaAzimuth: -Float(gesture.rotation), deltaElevation: 0)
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
            recognizedTap(at: gesture.location(in: view), pointer: lastTapPointer)
        }

        /// A single tap the recognizer accepted (the app tests' taps come in here too).
        func recognizedTap(at location: CGPoint, pointer: PointerKind) {
            guard CACurrentMediaTime() - lastDoubleTap > 0.3 else { return }
            // The lift of a Pencil hold isn't a tap too (it'd take the item back out).
            guard pointer != .pencil || CACurrentMediaTime() - lastPencilHold > 1.5 else { return }
            recentTaps = (recentTaps + [(location, CACurrentMediaTime())]).suffix(2)
            tap(at: location, pointer: pointer, double: false)
        }

        /// The last two single taps -- a double-tap's two are among them.
        private var recentTaps: [(location: CGPoint, time: CFTimeInterval)] = []
        /// How close a double-tap's two taps must land, in points. UIKit
        /// takes two quick taps quite far apart as one double-tap, and on the
        /// model that looks at the body (finger) or selects it (Pencil):
        /// picking two edges near each other in quick succession framed the
        /// body or replaced the edges with it.
        static let doubleTapSpread: CGFloat = 16

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            recognizedDoubleTap(at: gesture.location(in: view), pointer: lastTapPointer)
        }

        func recognizedDoubleTap(at second: CGPoint, pointer: PointerKind) {
            // Its second tap is where it was recognised; its first, the single
            // tap before that one (whichever order UIKit delivered them in).
            let earlier = recentTaps.filter { hypot($0.location.x - second.x, $0.location.y - second.y) > 1 }
            if let first = earlier.last ?? (recentTaps.count == 2 ? recentTaps.first : nil),
               CACurrentMediaTime() - first.time < 0.6,
               hypot(first.location.x - second.x, first.location.y - second.y) > Self.doubleTapSpread {
                return // two taps on two things, not a double-tap
            }
            lastDoubleTap = CACurrentMediaTime()
            tap(at: second, pointer: pointer, double: true)
        }

        /// Everything a tap on the canvas does, at a view-coordinate point --
        /// also reached via `SketchPlaneUnprojector.tap` from SwiftUI overlays
        /// that sit on top of the canvas and would otherwise swallow it
        /// (ROADMAP.md Phase 6l: the extrude arrow). Reports what's under it
        /// -- the pick, and the point on the open sketch's plane -- with the
        /// intent the preset gives the tap; the App layer does the rest.
        func tap(at location: CGPoint, pointer: PointerKind, double: Bool) {
            guard let tap = canvasTap(at: location, pointer: pointer, double: double) else { return }
            onTap?(tap)
            view?.setNeedsDisplay()
        }

        /// What a tap at `location` would report.
        func canvasTap(at location: CGPoint, pointer: PointerKind, double: Bool) -> CanvasTap? {
            guard let view, let renderer else { return nil }
            var local: Point2?
            if sketchDatum != nil {
                local = sketchPoint(at: location, in: view)
                reportScale(in: view, at: location)
            }
            let gesture: RawGesture = double ? .doubleTap(pointer) : .tap(pointer)
            let intent = IntentMapper.intent(for: gesture, context: intentContext(overHandle: false), preset: inputPreset)
            let pick = renderer.pick(at: location, viewSize: view.bounds.size)
            let ray = renderer.unprojectRay(at: location, viewSize: view.bounds.size)
            let nearbyEdge = renderer.pickEdge(near: location, radius: 12, viewSize: view.bounds.size)
            // U13 (Adam, on the phone: "it's hard to select an edge"): an
            // edge is ~2 px wide and a fingertip lands within ~8 pt of where
            // it meant to, so an edge that close beats the face it borders.
            let touchedEdge = renderer.pickEdge(near: location, radius: pointer == .pencil ? Self.pencilEdgeReach : Self.fingerEdgeReach,
                                                viewSize: view.bounds.size)
            return CanvasTap(pick: pick, sketchPoint: local, intent: intent, ray: ray, nearbyEdge: nearbyEdge,
                             touchedEdge: touchedEdge)
        }

        // MARK: Box select (ROADMAP.md Phase U10 ⚠)

        @objc func handleBoxPress(_ gesture: UILongPressGestureRecognizer) {
            guard let view = gesture.view else { return }
            let p = gesture.location(in: view)
            switch gesture.state {
            case .began: boxBegan(at: p)
            case .changed: boxMoved(to: p)
            case .ended: boxEnded(at: p)
            default: boxCancelled()
            }
        }

        func boxBegan(at p: CGPoint) {
            boxStart = p
            onBoxChanged?(CGRect(origin: p, size: .zero))
        }

        func boxMoved(to p: CGPoint) {
            guard let start = boxStart else { return }
            onBoxChanged?(Self.rect(start, p))
        }

        /// Everything wholly inside the box becomes the selection.
        func boxEnded(at p: CGPoint) {
            defer { boxCancelled() }
            guard let start = boxStart, let view, let renderer else { return }
            let r = Self.rect(start, p)
            guard r.width > 6 || r.height > 6 else { return }
            let size = view.bounds.size
            let candidates = (boxCandidates?() ?? []).map { candidate in
                (item: candidate.item, points: candidate.points.compactMap { renderer.project($0, viewSize: size) }
                    .map { (x: Double($0.x), y: Double($0.y)) })
            }
            // A point that didn't project (behind the camera) can't be inside.
            let complete = zip(candidates, boxCandidates?() ?? []).map { c, original in
                c.points.count == original.points.count ? c : (item: c.item, points: [])
            }
            onBoxSelect?(BoxSelect.inside((Double(r.minX), Double(r.minY), Double(r.maxX), Double(r.maxY)), candidates: complete))
            view.setNeedsDisplay()
        }

        func boxCancelled() {
            boxStart = nil
            onBoxChanged?(nil)
        }

        var isBoxSelecting: Bool { boxStart != nil }

        private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
            CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }

        /// Whether a Pencil touch here starts a box (no pen armed, nothing grabbable).
        func pencilBoxSelects(_ touch: UITouch, in view: MTKView) -> Bool {
            pencilBoxSelects(at: touch.location(in: view), in: view)
        }

        func pencilBoxSelects(at location: CGPoint, in view: MTKView) -> Bool {
            let over = grabbableTarget(at: location, in: view) != nil
            return IntentMapper.intent(for: .drag(.pencil, touches: 1), context: intentContext(overHandle: over),
                                       preset: inputPreset) == .boxSelect
        }

        /// The Pencil (or a pointer) hovering lights what a tap there would
        /// pick: in an open sketch, the sketch's line, text or shape (it used
        /// to light the model under the sketch); on the model, an edge within
        /// the Pencil's reach before the face it borders, as a tap does.
        @objc func handleHover(_ gesture: UIHoverGestureRecognizer) {
            guard let view = gesture.view as? MTKView, let renderer else { return }
            let location = gesture.location(in: view)
            let hovering = gesture.state == .began || gesture.state == .changed
            if sketchDatum != nil {
                renderer.highlight = nil
                let point = hovering ? sketchPoint(at: location, in: view) : nil
                if hovering { reportScale(in: view, at: location) }
                renderer.update(sketchHover: sketchHoverOutline?(point) ?? [])
            } else if hovering {
                renderer.highlight = renderer.pickEdge(near: location, radius: Self.pencilEdgeReach, viewSize: view.bounds.size)
                    ?? renderer.pick(at: location, viewSize: view.bounds.size)
            } else {
                renderer.highlight = nil
            }
            view.setNeedsDisplay()
        }

        /// How near an edge a tap picks it over the face it borders, in
        /// points (Adam: "it's pretty hard to select an edge" -- was 4 for
        /// the Pencil, 8 for a finger).
        static let pencilEdgeReach: CGFloat = 8
        static let fingerEdgeReach: CGFloat = 11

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

        func reportScale(in view: MTKView, at location: CGPoint? = nil) {
            if let scale = planeUnitsPerPoint(in: view) { onSketchScaleChanged?(scale) }
            if let location, let metric = screenMetric(at: location, in: view) { onSketchMetricChanged?(metric) }
            if let metric = screenMetric(at: CGPoint(x: view.bounds.midX, y: view.bounds.midY), in: view) {
                onSketchViewMetricChanged?(metric)
            }
        }

        /// The plane under `location`, as it lies on screen there.
        func screenMetric(at location: CGPoint, in view: MTKView) -> SketchScreenMetric? {
            let step: CGFloat = 4
            guard let p = sketchPoint(at: location, in: view),
                  let x = sketchPoint(at: CGPoint(x: location.x + step, y: location.y), in: view),
                  let y = sketchPoint(at: CGPoint(x: location.x, y: location.y + step), in: view) else { return nil }
            let s = Double(step)
            return SketchScreenMetric(ex: Point2(x: (x.x - p.x) / s, y: (x.y - p.y) / s),
                                      ey: Point2(x: (y.x - p.x) / s, y: (y.y - p.y) / s))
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
            guard toolMode == .none, let local = sketchPoint(at: location, in: view),
                  let metric = screenMetric(at: location, in: view) else { return nil }
            // Finger-sized on screen (12 pt), measured on screen -- at any
            // zoom, and on a plane seen at an angle (`SketchScreenMetric`).
            let radius: Double = 12
            onSketchMetricChanged?(metric) // `selectionHitTest` below measures with it too

            var bestPoint: (id: SketchPointID, distance: Double)?
            for (id, position) in activeSketchPointPositions {
                let d = metric.length(Point2(x: position.x - local.x, y: position.y - local.y))
                if d <= radius, bestPoint == nil || d < bestPoint!.distance {
                    bestPoint = (id, d)
                }
            }
            if let bestPoint { return .point(bestPoint.id) }

            var bestDimension: (id: SketchEntityID, distance: Double)?
            for (id, segment) in activeDimensionLinePositions {
                let d = metric.distance(from: local, toSegment: segment.a, segment.b)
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
            sketchTouchBegan(at: touch.preciseLocation(in: view), in: view)
        }

        func sketchTouchBegan(at location: CGPoint, in view: MTKView) {
            guard let point = sketchPoint(at: location, in: view) else { return }
            let grabbedTarget = grabbableTarget(at: location, in: view)
            reportScale(in: view, at: location)
            onSketchTouchBegan?(point, grabbedTarget)
            view.setNeedsDisplay()
        }

        func sketchTouchMoved(_ touch: UITouch, in view: MTKView, event: UIEvent?) {
            // SS7.2: coalescedTouches for full 240Hz stroke fidelity --
            // feed every coalesced sample through, not just the one
            // location touchesMoved itself reports.
            //
            // Only the newest, now: nothing keeps the samples in between (a
            // stroke is its start and end, a drag its latest point), and each
            // one re-laid out the whole sketch -- four times a frame with the
            // Pencil, for a preview showing only the last (perf sweep: ~3-6
            // ms a frame on device at 50 entities).
            let sample = event?.coalescedTouches(for: touch)?.last ?? touch
            sketchTouchMoved(at: sample.preciseLocation(in: view), in: view)
        }

        func sketchTouchMoved(at location: CGPoint, in view: MTKView) {
            if let point = sketchPoint(at: location, in: view) {
                onSketchTouchMoved?(point)
            }
            view.setNeedsDisplay()
        }

        func sketchTouchEnded(_ touch: UITouch, in view: MTKView) {
            sketchTouchEnded(at: touch.preciseLocation(in: view), in: view)
        }

        func sketchTouchEnded(at location: CGPoint, in view: MTKView) {
            guard let point = sketchPoint(at: location, in: view) else {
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
final class SketchCapableMTKView: MTKView {
    weak var coordinator: MetalView.Coordinator?
    private var activeSketchTouch: UITouch?
    /// A Pencil touch that may become a hold (HANDOFF 6.7), where it landed,
    /// and the timer that decides.
    private var holdTouch: UITouch?
    private var holdStart: CGPoint = .zero
    private var holdTimer: DispatchWorkItem?
    /// Set once a hold fires: the rest of that touch does nothing.
    private var holdFired = false

    private func cancelHold() {
        holdTimer?.cancel()
        holdTimer = nil
        holdTouch = nil
    }

    private func startHold(_ touch: UITouch) {
        cancelHold()
        holdFired = false
        holdTouch = touch
        holdStart = touch.location(in: self)
        let timer = DispatchWorkItem { [weak self] in
            guard let self, let coordinator = self.coordinator, self.holdTouch != nil else { return }
            self.holdFired = true
            self.holdTimer = nil
            // A stroke or box it began is dropped: it was a hold all along.
            if self.activeSketchTouch != nil { coordinator.sketchTouchCancelled(); self.activeSketchTouch = nil }
            if self.boxTouch != nil { coordinator.boxCancelled(); self.boxTouch = nil; self.boxStartPoint = nil }
            coordinator.pencilHeld(at: self.holdStart)
        }
        holdTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + MetalView.Coordinator.pencilHoldDuration, execute: timer)
    }
    /// A Pencil dragging out a box (ROADMAP.md Phase U10 ⚠).
    private var boxTouch: UITouch?
    private var boxMoved = false
    private var boxStartPoint: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let coordinator else { return }

        if activeSketchTouch == nil {
            // ROADMAP.md Phase U1: the intent layer decides which touch this
            // stream takes -- a Pencil wins if there is one (SS7.1), else a
            // lone finger -- and only when the preset says that touch draws or
            // it landed on something grabbable (`rawStreamClaims`). Otherwise
            // it's left to the camera recognizers.
            let count = event?.allTouches?.count ?? touches.count
            if let pencilTouch = touches.first(where: { $0.type == .pencil }) {
                coordinator.onPencilSeen?()
                startHold(pencilTouch)
                if coordinator.rawStreamClaims(pencilTouch, touchCount: 1, in: self) {
                    activeSketchTouch = pencilTouch
                } else if boxTouch == nil, coordinator.pencilBoxSelects(pencilTouch, in: self) {
                    boxTouch = pencilTouch
                    boxMoved = false
                    boxStartPoint = pencilTouch.location(in: self)
                }
            } else if let touch = touches.first, coordinator.rawStreamClaims(touch, touchCount: count, in: self) {
                activeSketchTouch = touch
            }
        }
        guard let activeSketchTouch, touches.contains(activeSketchTouch) else { return }
        coordinator.sketchTouchBegan(activeSketchTouch, in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        if let holdTouch, touches.contains(holdTouch) {
            let p = holdTouch.location(in: self)
            if hypot(p.x - holdStart.x, p.y - holdStart.y) > MetalView.Coordinator.pencilHoldAllowance { cancelHold() }
        }
        if holdFired { return }
        if let boxTouch, touches.contains(boxTouch), let coordinator, let start = boxStartPoint {
            let p = boxTouch.location(in: self)
            if !boxMoved {
                // Only once it's clearly a drag: a Pencil tap still selects.
                guard hypot(p.x - start.x, p.y - start.y) > 6 else { return }
                boxMoved = true
                coordinator.boxBegan(at: start)
            }
            coordinator.boxMoved(to: p)
        }
        guard let coordinator, let activeSketchTouch, touches.contains(activeSketchTouch) else { return }
        coordinator.sketchTouchMoved(activeSketchTouch, in: self, event: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        if let holdTouch, touches.contains(holdTouch) { cancelHold() }
        if holdFired { holdFired = false; activeSketchTouch = nil; return }
        if let boxTouch, touches.contains(boxTouch) {
            if boxMoved { coordinator?.boxEnded(at: boxTouch.location(in: self)) }
            self.boxTouch = nil
            boxStartPoint = nil
        }
        guard let coordinator, let activeSketchTouch, touches.contains(activeSketchTouch) else { return }
        coordinator.sketchTouchEnded(activeSketchTouch, in: self)
        self.activeSketchTouch = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        if let holdTouch, touches.contains(holdTouch) { cancelHold() }
        holdFired = false
        if let boxTouch, touches.contains(boxTouch) {
            coordinator?.boxCancelled()
            self.boxTouch = nil
            boxStartPoint = nil
        }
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
    /// The world ray under a view point, and a world point's place on screen
    /// (ROADMAP.md U12: dragging the Move pivot in 3D).
    var ray: ((CGPoint) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)?)?
    var project: ((SIMD3<Float>) -> CGPoint?)?
    /// A tap on the canvas at a view-coordinate point, as if it had landed
    /// on the canvas itself (ROADMAP.md Phase 6l).
    var tap: ((CGPoint) -> Void)?
}

/// An axis-aligned box in world space -- what the view controls frame.
struct SceneBounds: Equatable {
    var min: Point3
    var max: Point3
}

/// What the view controls (and Phase U4's "look at this face") ask of the
/// camera.
enum CameraCommand {
    /// A standard view, framing `bounds` (the model, or nothing to frame).
    case standard(StandardView, bounds: SceneBounds?)
    /// Frame `bounds` from where the camera already looks.
    case fit(SceneBounds?)
    case setOrthographic(Bool)
    /// Look straight at a plane through `point` with outward `normal`. For a
    /// plane facing straight up or down, `azimuthIfVertical` sets the turn
    /// (else the current one is kept).
    case lookAt(point: Point3, normal: Vector3, radius: Double, azimuthIfVertical: Double? = nil)
    /// Back to a saved camera (ROADMAP.md Phase U11: saved views).
    case restore(Camera)
}

/// The camera's handle for SwiftUI and `AppModel` -- same plain-reference-box
/// reasoning as `SketchPlaneUnprojector` for `perform` (written during view
/// update, read later). `isOrthographic` is published for the toggle's label.
@MainActor
final class CameraControl: ObservableObject {
    @Published var isOrthographic = false
    var perform: ((CameraCommand) -> Void)?
    /// The camera as it is now (saved views).
    var snapshot: (() -> Camera?)?
    /// The 3D view as an image, after the next frame (project thumbnails).
    var capture: ((@escaping @MainActor @Sendable (CGImage?) -> Void) -> Void)?
}
