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
    var toolMode: ToolMode
    var sketchDatum: Datum?
    var onPick: ((PickResult?) -> Void)?
    var onCameraDistanceChanged: ((Float) -> Void)?
    var onSketchTouchBegan: ((Point2) -> Void)?
    var onSketchTouchMoved: ((Point2) -> Void)?
    var onSketchTouchEnded: ((Point2) -> Void)?
    var onSketchTouchCancelled: (() -> Void)?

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
        context.coordinator.onPick = onPick
        context.coordinator.renderer?.onDistanceChanged = onCameraDistanceChanged
        context.coordinator.toolMode = toolMode
        context.coordinator.sketchDatum = sketchDatum
        context.coordinator.onSketchTouchBegan = onSketchTouchBegan
        context.coordinator.onSketchTouchMoved = onSketchTouchMoved
        context.coordinator.onSketchTouchEnded = onSketchTouchEnded
        context.coordinator.onSketchTouchCancelled = onSketchTouchCancelled

        // SS7.6's one narrow branch point: which gesture drives which
        // camera method flips here, everything else about `Camera` is
        // untouched.
        let toolActive = toolMode != .none
        context.coordinator.orbitRecognizer?.isEnabled = !toolActive
        context.coordinator.rotationRecognizer?.isEnabled = toolActive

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
        uiView.setNeedsDisplay(uiView.bounds)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var renderer: Renderer?
        weak var view: MTKView?
        var orbitRecognizer: UIPanGestureRecognizer?
        var rotationRecognizer: UIRotationGestureRecognizer?

        var onPick: ((PickResult?) -> Void)?
        var toolMode: ToolMode = .none
        var sketchDatum: Datum?
        var onSketchTouchBegan: ((Point2) -> Void)?
        var onSketchTouchMoved: ((Point2) -> Void)?
        var onSketchTouchEnded: ((Point2) -> Void)?
        var onSketchTouchCancelled: (() -> Void)?

        /// Selection made by a tap, kept displayed while a hover isn't
        /// active over something else -- hover shows a live preview
        /// (SS7.3) but shouldn't stomp on what was actually committed.
        private var selected: PickResult?

        // MARK: Camera gestures (finger-only, SS7.1)

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touch.type != .pencil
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
            view.setNeedsDisplay()
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            let scale = (renderer?.camera.distance ?? 150) * 0.002
            renderer?.camera.pan(deltaX: Float(-translation.x) * scale, deltaY: Float(translation.y) * scale)
            gesture.setTranslation(.zero, in: view)
            view.setNeedsDisplay()
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            renderer?.camera.zoom(factor: Float(gesture.scale))
            gesture.scale = 1
            gesture.view?.setNeedsDisplay()
        }

        @objc func handleRotation(_ gesture: UIRotationGestureRecognizer) {
            renderer?.camera.orbit(deltaAzimuth: Float(gesture.rotation), deltaElevation: 0)
            gesture.rotation = 0
            gesture.view?.setNeedsDisplay()
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view, let renderer else { return }
            let pick = renderer.pick(at: gesture.location(in: view), viewSize: view.bounds.size)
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

        func sketchTouchBegan(_ touch: UITouch, in view: MTKView) {
            guard let point = sketchPoint(at: touch.preciseLocation(in: view), in: view) else { return }
            onSketchTouchBegan?(point)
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
/// the camera gestures never fight over the same one-finger touch.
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
        guard let coordinator, coordinator.toolMode != .none else { return }

        if activeSketchTouch == nil {
            if let pencilTouch = touches.first(where: { $0.type == .pencil }) {
                activeSketchTouch = pencilTouch
            } else if (event?.allTouches?.count ?? touches.count) == 1, let touch = touches.first {
                activeSketchTouch = touch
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
