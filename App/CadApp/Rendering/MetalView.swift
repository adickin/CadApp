import SwiftUI
import MetalKit
import CadKernel

/// SwiftUI wrapper around MTKView. Camera is finger-only per
/// cad-app-design.md SS7.1 ("Pencil draws and selects. Fingers move the
/// camera. Never both.") -- one-finger drag orbits, two-finger drag pans,
/// pinch zooms.
///
/// Phase 3 (ROADMAP.md) adds picking: a one-finger tap selects a face/edge,
/// and (on iPads where a Pencil supports it) `UIHoverGestureRecognizer`
/// drives the hover highlight from SS7.3. Both go through the same
/// `Renderer.pick(at:viewSize:)` ID-buffer read. This is deliberately *not*
/// SS7.2's raw-`UITouch` Pencil plumbing (coalescedTouches/predictedTouches,
/// touch-type-based finger-vs-Pencil routing) -- that's Phase 4 scope, once
/// there's real ink/sketch geometry for it to matter for.
/// `UIHoverGestureRecognizer` is a coarser, separate API (pointer/Pencil
/// proximity only) that's enough to exercise hover-highlight now without
/// anticipating Phase 4's input model.
struct MetalView: UIViewRepresentable {
    var mesh: Mesh?
    var edges: EdgePolylines?
    var onPick: ((PickResult?) -> Void)?
    var onCameraDistanceChanged: ((Float) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("MetalView: no Metal device available")
        }
        let view = MTKView(frame: .zero, device: device)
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
        view.addGestureRecognizer(orbit)

        let pan = UIPanGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 2
        view.addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        view.addGestureRecognizer(pinch)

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
        if let mesh {
            context.coordinator.renderer?.update(mesh: mesh)
        }
        if let edges {
            context.coordinator.renderer?.update(edges: edges)
        }
        uiView.setNeedsDisplay(uiView.bounds)
    }

    @MainActor
    final class Coordinator: NSObject {
        var renderer: Renderer?
        weak var view: MTKView?
        var onPick: ((PickResult?) -> Void)?
        /// Selection made by a tap, kept displayed while a hover isn't
        /// active over something else -- hover shows a live preview
        /// (SS7.3) but shouldn't stomp on what was actually committed.
        private var selected: PickResult?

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
    }
}
