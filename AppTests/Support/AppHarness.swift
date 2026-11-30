import XCTest
import SwiftUI
import MetalKit
import CadKernel
@testable import CadApp

/// The app, in-process: the real `ContentView` around a fresh `AppModel`, in
/// a landscape window the size of the screen, drawing with the real
/// `Renderer` -- so a tap reads the real pick buffer and goes through the
/// same `MetalView.Coordinator` code a finger's does (edge reach, the
/// raw-stream-or-recognizer routing, double-tap spread), into the real
/// `AppModel.handleTap`.
///
/// What it skips is XCUITest itself: no second process, no accessibility
/// queries, no `sleep`s, no hunting for buttons. Tools are run by calling
/// the model, as the buttons do; what a test checks is the model's state
/// (`selectionLabel`, the history, field values), not text on screen.
/// Places on the model are found by projecting world points with the real
/// camera, so a test says "the box's top-front edge", not "(531, 207)".
///
/// Why (Adam: the UI tests "take a really long time, they seem very
/// fragile, and you're constantly fixing them"): a suite of these runs in
/// seconds, and a moved panel doesn't break a test about selecting edges.
/// XCUITest is kept for what only it can check -- layout, real gestures,
/// controls that need a real tap (`UITests/`).
@MainActor
final class AppHarness {
    let model: AppModel
    let window: UIWindow
    let view: MTKView
    let coordinator: MetalView.Coordinator
    var renderer: Renderer { coordinator.renderer! }
    var size: CGSize { view.bounds.size }
    private let projectsFolder: URL

    /// A fresh app: an empty project in a temporary folder, the default Home
    /// view. `preset` is the input preset (the UI tests' `-inputPreset`);
    /// the default resolves to Finger Only until a Pencil is seen, as a fresh
    /// install does.
    static func launch(preset: InputPresetSetting = .automatic,
                       file: StaticString = #filePath, line: UInt = #line) async throws -> AppHarness {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppTests-\(UUID().uuidString)", isDirectory: true)
        let store = ProjectStore(root: folder, thumbnailsFolder: folder.appendingPathComponent("Thumbnails", isDirectory: true))
        let model = AppModel(store: store)
        model.inputPresetSetting = preset
        model.pencilSeen = false
        model.selectionFilter = SelectionFilter()

        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("no window scene to host the app in")
        }
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = UIHostingController(rootView: ContentView(model: model))
        window.makeKeyAndVisible()

        var found: SketchCapableMTKView?
        try await waitUntil(timeout: 5, "the canvas appears", file: file, line: line) {
            window.layoutIfNeeded()
            found = Self.canvas(in: window)
            return found?.coordinator?.renderer != nil
        }
        let view = found!
        let harness = AppHarness(model: model, window: window, view: view, coordinator: view.coordinator!, folder: folder)
        try await harness.settle(file: file, line: line)
        return harness
    }

    private init(model: AppModel, window: UIWindow, view: MTKView, coordinator: MetalView.Coordinator, folder: URL) {
        self.model = model
        self.window = window
        self.view = view
        self.coordinator = coordinator
        self.projectsFolder = folder
    }

    /// Takes the window down (call from `tearDown`, or a `defer`).
    func close() {
        window.isHidden = true
        window.rootViewController = nil
        try? FileManager.default.removeItem(at: projectsFolder)
    }

    private static func canvas(in view: UIView) -> SketchCapableMTKView? {
        if let canvas = view as? SketchCapableMTKView { return canvas }
        for sub in view.subviews { if let canvas = canvas(in: sub) { return canvas } }
        return nil
    }

    // MARK: - Waiting

    /// Until the model has evaluated and meshed, the camera has landed, and
    /// two pick-buffer frames drawn after that have come back from the GPU --
    /// what a tap reads is then the model as it is now.
    func settle(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await Self.waitUntil(timeout: timeout, "the model settles", file: file, line: line) { [self] in
            view.setNeedsDisplay()
            return model.isIdle && !renderer.isAnimatingCamera
        }
        let frames = renderer.pickFramesCompleted
        try await Self.waitUntil(timeout: timeout, "the canvas redraws", file: file, line: line) { [self] in
            view.setNeedsDisplay()
            return renderer.pickFramesCompleted >= frames + 2
        }
    }

    static func waitUntil(timeout: TimeInterval, _ what: String, file: StaticString = #filePath, line: UInt = #line,
                          _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("timed out waiting until \(what)", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// A pause longer than the double-tap windows, so two taps are two taps.
    func pause() async throws {
        try await Task.sleep(for: .milliseconds(450))
    }

    // MARK: - Touch

    /// A tap at a view point, routed as a real one is: a touch the raw stream
    /// claims (a sketch tool armed, a grabbable point) reads its own tap;
    /// anything else goes to the tap recognizer.
    func tap(_ p: CGPoint, pointer: PointerKind = .finger,
             file: StaticString = #filePath, line: UInt = #line) async throws {
        try await settle(file: file, line: line)
        if coordinator.rawStreamClaims(at: p, pointer: pointer, touchCount: 1, in: view) {
            coordinator.sketchTouchBegan(at: p, in: view)
            coordinator.sketchTouchEnded(at: p, in: view)
        } else {
            coordinator.recognizedTap(at: p, pointer: pointer)
        }
        try await settle(file: file, line: line)
    }

    /// Several taps in quick succession (no settling between them): what
    /// quick taps on different things deliver.
    func quickTaps(_ points: [CGPoint], pointer: PointerKind = .finger) async throws {
        try await settle()
        for p in points { coordinator.recognizedTap(at: p, pointer: pointer) }
        try await settle()
    }

    /// A double-tap: UIKit delivers two single taps, then the double-tap.
    func doubleTap(_ p: CGPoint, pointer: PointerKind = .finger) async throws {
        try await settle()
        coordinator.recognizedTap(at: p, pointer: pointer)
        coordinator.recognizedTap(at: p, pointer: pointer)
        coordinator.recognizedDoubleTap(at: p, pointer: pointer)
        try await settle()
    }

    /// A one-touch drag. Returns false when the raw stream doesn't take it
    /// (then it would orbit the camera, or start a box select).
    @discardableResult
    func drag(from a: CGPoint, to b: CGPoint, steps: Int = 8, pointer: PointerKind = .finger,
              file: StaticString = #filePath, line: UInt = #line) async throws -> Bool {
        try await settle(file: file, line: line)
        guard coordinator.rawStreamClaims(at: a, pointer: pointer, touchCount: 1, in: view) else { return false }
        coordinator.sketchTouchBegan(at: a, in: view)
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            coordinator.sketchTouchMoved(at: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), in: view)
        }
        coordinator.sketchTouchEnded(at: b, in: view)
        try await settle(file: file, line: line)
        return true
    }

    /// A box drag (a finger's hold-then-drag, or the Pencil's), corner to corner.
    func boxSelect(from a: CGPoint, to b: CGPoint) async throws {
        try await settle()
        coordinator.boxBegan(at: a)
        coordinator.boxMoved(to: b)
        coordinator.boxEnded(at: b)
        try await settle()
    }

    // MARK: - Where things are on screen

    static let screenCentre = CGPoint(x: 437, y: 201)
    var centre: CGPoint { CGPoint(x: view.bounds.midX, y: view.bounds.midY) }

    /// A world point (mm) on screen, with the camera as it is.
    func screen(_ p: Point3, file: StaticString = #filePath, line: UInt = #line) -> CGPoint {
        guard let s = renderer.project(SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)), viewSize: size) else {
            XCTFail("\(p) is behind the camera", file: file, line: line)
            return CGPoint(x: -1000, y: -1000)
        }
        return s
    }

    func screen(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { screen(Point3(x: x, y: y, z: z)) }

    /// A point on the open sketch's plane, in its own 2D coordinates, on screen.
    func screen(sketch p: Point2) -> CGPoint {
        screen(model.sketchDatum!.worldPoint(from: p))
    }

    /// Where on screen the default box (40×30×20 at the origin) has its corners.
    func boxCorner(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { screen(x, y, z) }

    // MARK: - Common steps

    /// Runs a tool the way its button does.
    func use(_ tool: ToolID) async throws {
        model.invoke(tool)
        try await settle()
    }

    /// The panel's ✓.
    func done() async throws {
        model.confirmPanel()
        try await settle()
    }

    /// The panel's ✕.
    func cancel() async throws {
        model.cancelPanel()
        try await settle()
    }

    /// Box from the Create menu, then ✓: the default 40×30×20, selected.
    func addBox() async throws {
        try await use(.box)
        try await done()
    }

    /// Clears the selection, as an empty tap does.
    func clear() async throws {
        model.selection.clear()
        try await settle()
    }

    /// A sketch on the ground (Top, XY), seen from straight above so screen
    /// directions are the plane's (what `sketchOnGrid` does in the UI tests).
    func sketchOnGround() async throws {
        model.camera.perform?(.standard(.top, bounds: model.sceneBounds))
        try await settle()
        try await use(.sketch)
        model.beginSketchOnPlane(BuiltInDatum.worldXY)
        try await settle()
    }

    /// The labels of the open sketch's dimensions, as shown.
    var dimensionTexts: [String] { model.sketchDimensionLabels.map(\.text) }

    /// The plain lengths among them (not radii or angles).
    var lengthLabels: [Double] { dimensionTexts.compactMap(Double.init) }

    /// What the selection bar says (the UI tests' `staticTexts["4 edges"]`).
    var selected: String? { model.selectionLabel }

    /// Each History step's line, in order.
    var history: [String] {
        model.doc.historySteps.compactMap { model.doc.nodes[$0]?.operation }.map(OperationLabel.text(for:))
    }

    /// The live bodies' names, in the Outliner's order.
    var bodyNames: [String] { model.bodies.map(\.name) }

    /// The open sketch's constraints as the Constraints page lists them.
    var constraintTitles: [String] { model.constraintRows.map(\.title) }

    /// The tools the Smart menu offers for the selection (shown and under More).
    var offered: Set<ToolID> {
        let tools = model.suggestedTools
        return Set((tools.shown + tools.more).map(\.id))
    }

    /// A spot on the canvas with nothing under it (checked against the pick
    /// buffer): lower right, where the UI tests tapped to clear.
    func emptySpot(file: StaticString = #filePath, line: UInt = #line) -> CGPoint {
        for p in [CGPoint(x: 700, y: 330), CGPoint(x: 780, y: 300), CGPoint(x: 160, y: 330), CGPoint(x: 700, y: 120)]
        where renderer.pick(at: p, viewSize: size) == nil && renderer.pickEdge(near: p, radius: 12, viewSize: size) == nil {
            return p
        }
        XCTFail("no empty spot on the canvas", file: file, line: line)
        return CGPoint(x: 700, y: 330)
    }

    /// Any failure the model is showing for a step.
    var failures: [String] { Array(model.evaluationErrors.values) }
}

// MARK: - Seeing the screen

extension AppHarness {
    /// The window as drawn, as a PNG at `name`.png in `$APP_SCREENSHOTS` (or
    /// the temporary folder) -- for looking at a layout, not for asserting.
    @discardableResult
    func screenshot(_ name: String) -> URL {
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        let image = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let folder = ProcessInfo.processInfo.environment["APP_SCREENSHOTS"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let url = folder.appendingPathComponent("\(name).png")
        try? image.pngData()?.write(to: url)
        return url
    }
}

extension XCTestCase {
    /// A fresh in-process app, closed when the test ends.
    @MainActor
    func launchApp(preset: InputPresetSetting = .automatic,
                   file: StaticString = #filePath, line: UInt = #line) async throws -> AppHarness {
        let app = try await AppHarness.launch(preset: preset, file: file, line: line)
        addTeardownBlock { @MainActor in app.close() }
        return app
    }
}
