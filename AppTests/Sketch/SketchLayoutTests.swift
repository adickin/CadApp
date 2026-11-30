import XCTest
import Combine
import CadKernel
@testable import CadApp

/// HANDOFF 6.2: drawing and dragging in a sketch only redo what changed.
@MainActor
final class SketchLayoutTests: XCTestCase {
    private var app: AppHarness!
    private var c: CGPoint { app.centre }
    private func at(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: c.x + dx, y: c.y + dy) }

    override func setUp() async throws {
        app = try await launchApp(preset: .fingerOnly)
        try await app.sketchOnGround()
    }

    /// 6.2.1, 6.2.4, 6.2.6: mid-stroke only the stroke's own layer changes;
    /// the committed lines, the letters, labels and selection outlines aren't
    /// rebuilt or re-sent on every sample.
    func testAStrokeOnlyRedrawsItsPreview() async throws {
        try await app.use(.text)
        try await app.tap(at(0, 80))
        try await app.tap(at(250, 60))
        try await app.use(.line)
        let drew = try await app.drag(from: at(-120, -60), to: at(120, -60)) // a line, committed
        XCTAssertTrue(drew)
        try await app.use(.rectangle)
        let model = app.model
        model.sketchTouchBegan(app.coordinator.unprojectToSketchPlane(at: at(-80, -20))!, grabbedTarget: nil)
        // The first sample may catch the committed layers up; the rest mustn't touch them.
        model.sketchTouchMoved(app.coordinator.unprojectToSketchPlane(at: at(-78, -19))!)
        // Each layer counted on its own (a @Published sends its value on subscribing: dropped).
        var committed = 0, previews = 0
        let subs = [
            model.$sketchPolylines.dropFirst().sink { _ in committed += 1 },
            model.$sketchTextPolylines.dropFirst().sink { _ in committed += 1 },
            model.$sketchDimensionLines.dropFirst().sink { _ in committed += 1 },
            model.$sketchDimensionLabels.dropFirst().sink { _ in committed += 1 },
            model.$sketchSelectionOutlines.dropFirst().sink { _ in committed += 1 },
            model.$sketchPreviewPolylines.dropFirst().sink { _ in previews += 1 },
        ]
        for i in 1...20 {
            model.sketchTouchMoved(app.coordinator.unprojectToSketchPlane(at: at(-80 + CGFloat(i) * 6, -20 + CGFloat(i) * 3))!)
        }
        subs.forEach { $0.cancel() }
        XCTAssertEqual(committed, 0, "nothing committed changed mid-stroke")
        XCTAssertGreaterThanOrEqual(previews, 15, "the preview followed the samples")
        model.sketchTouchEnded(app.coordinator.unprojectToSketchPlane(at: at(40, 40))!)
        try await app.settle()
        XCTAssertEqual(model.sketchPreviewPolylines, [], "the preview goes when the stroke commits")
        XCTAssertEqual(app.lengthLabels.count, 3, "the line and the rectangle's two sides: \(app.dimensionTexts)")
    }

    /// 6.2.10: a slow pinch -- 4% at a time, never the 10% that lays the
    /// labels out again -- still lays them out once it has added up.
    func testASlowPinchStillLaysTheSketchOut() async throws {
        try await app.use(.point)
        try await app.tap(at(30, 30)) // a point's mark is sized on screen
        let before = app.model.sketchPolylines
        let start = app.model.sketchPlaneUnitsPerPoint
        for step in 1...6 { app.model.sketchPlaneUnitsPerPoint = start * pow(1.04, Double(step)) }
        XCTAssertNotEqual(app.model.sketchPolylines, before, "the mark was redrawn for the new scale")
    }

    /// 6.2.5: with nothing changing, the canvas doesn't draw.
    func testAnIdleCanvasDoesNotDraw() async throws {
        try await app.drag(from: at(-80, 40), to: at(80, 40))
        try await app.settle()
        let frames = app.renderer.pickFramesCompleted
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertLessThanOrEqual(app.renderer.pickFramesCompleted - frames, 1, "no frames while idle")
        app.view.setNeedsDisplay()
        try await AppHarness.waitUntil(timeout: 2, "a requested frame draws") { app.renderer.pickFramesCompleted > frames }
    }

    /// 6.2.5: a camera move still animates to the end on its own.
    func testACameraMoveAnimatesToTheEnd() async throws {
        let from = app.renderer.camera
        app.model.goHome()
        try await AppHarness.waitUntil(timeout: 3, "the move lands") { !app.renderer.isAnimatingCamera }
        XCTAssertNotEqual(app.renderer.camera.elevation, from.elevation, "it got there")
    }
}
