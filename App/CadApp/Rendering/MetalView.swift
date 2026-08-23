import SwiftUI
import MetalKit
import CadKernel

/// SwiftUI wrapper around MTKView. Camera is finger-only per
/// cad-app-design.md SS7.1 ("Pencil draws and selects. Fingers move the
/// camera. Never both.") -- one-finger drag orbits, two-finger drag pans,
/// pinch zooms. Pencil handling (raw UITouch, hover) is Phase 4 (sketching).
struct MetalView: UIViewRepresentable {
    var mesh: Mesh?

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

        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        if let mesh {
            context.coordinator.renderer?.update(mesh: mesh)
            uiView.setNeedsDisplay(uiView.bounds)
        }
    }

    final class Coordinator: NSObject {
        var renderer: Renderer?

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
    }
}
