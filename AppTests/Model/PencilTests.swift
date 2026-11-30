import XCTest
import CadKernel
@testable import CadApp

/// HANDOFF 6.7: Apple Pencil 2's stand-ins for Pencil Pro's squeeze. The
/// recognizing (a still tip for 0.5 s, the side double-tap) needs the real
/// Pencil; what they do is tested here.
@MainActor
final class PencilTests: XCTestCase {
    /// Holding the tip still on a face selects it and opens the Smart menu at
    /// the tip; holding again on what's selected doesn't take it out.
    func testAHoldSelectsAndOpensTheMenuAtTheTip() async throws {
        let app = try await launchApp(preset: .touchAndPen)
        try await app.addBox()
        try await app.clear()
        let face = app.screen(20, 15, 20)
        app.coordinator.pencilHeld(at: face)
        try await app.settle()
        XCTAssertEqual(app.selected, "Face of Body 1")
        XCTAssertEqual(app.model.smartMenuAnchor, face, "the menu opens at the tip")
        app.coordinator.pencilHeld(at: face)
        try await app.settle()
        XCTAssertEqual(app.selected, "Face of Body 1", "a hold never takes it out")
        // The lift right after isn't a second tap.
        app.coordinator.recognizedTap(at: face, pointer: .pencil)
        try await app.settle()
        XCTAssertEqual(app.selected, "Face of Body 1")
        try await app.pause()
        try await Task.sleep(for: .seconds(1.2))
        try await app.tap(app.emptySpot())
        XCTAssertNil(app.model.smartMenuAnchor, "a plain tap puts the menu back at its edge")
    }

    /// The double-tap swaps between the last two pens.
    func testDoubleTapSwapsToTheLastPen() async throws {
        let app = try await launchApp(preset: .touchAndPen)
        try await app.sketchOnGround()
        try await app.use(.circle)
        try await app.use(.trim)
        XCTAssertEqual(app.model.toolMode, .trim)
        app.model.pencilDoubleTapped()
        XCTAssertEqual(app.model.toolMode, .circle)
        app.model.pencilDoubleTapped()
        XCTAssertEqual(app.model.toolMode, .trim)
    }
}
