import XCTest

/// ROADMAP.md Phase 6l: "if I extrude a face I can't select an extruded face
/// and then draw on top of it". Coordinates are in landscape points on the
/// iPhone 17 Pro simulator (874x402); the canvas centre lands on the default
/// box's top face at the default camera.
final class FaceSketchTests: XCTestCase {
    private let cx: CGFloat = 367, cy: CGFloat = 201
    private var app: XCUIApplication!

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Box, then a circle sketched on its top face and extruded as a New Body
    /// (the default) -- which stages it.
    @MainActor
    private func buildBoxWithStagedCylinderOnTop() {
        app = XCUIApplication()
        app.launchArguments = ["-freshDocument"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        app.buttons["Box"].tap(); sleep(1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add'")).firstMatch.tap(); sleep(2)
        app.buttons["Sketch"].tap(); sleep(1)
        at(cx, cy).tap(); sleep(1)
        app.buttons["Draw on Selected Face"].tap(); sleep(1)
        app.buttons["Circle"].tap(); sleep(1)
        at(cx, cy).press(forDuration: 0.3, thenDragTo: at(cx + 45, cy)); sleep(1)
        at(cx - 15, cy + 10).tap(); sleep(1) // inside the circle: select its region
        app.buttons["Extrude Selected Face"].tap(); sleep(2)
        XCTAssertTrue(app.staticTexts["Staged"].exists, "the extrusion should be a staged body")
    }

    @MainActor
    func testCanSketchOnTopOfAStagedExtrusion() throws {
        buildBoxWithStagedCylinderOnTop()
        app.buttons["Sketch"].tap(); sleep(1)
        at(cx, cy).tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["That face belongs to a staged body -- combine it in first."].exists)
        XCTAssertTrue(app.staticTexts["Face selected"].exists, "the extruded body's top face should be selectable")
        app.buttons["Draw on Selected Face"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "a sketch should be open on the new face")
    }

    /// Tapping the extrude arrow without dragging goes through to the canvas.
    /// Only a canvas tap puts the arrow away (`AppModel.handlePick`), so the
    /// arrow vanishing is the proof; before 6l the arrow swallowed the tap
    /// (a zero-length drag) and stayed up.
    @MainActor
    func testTappingTheExtrudeArrowReachesTheCanvas() throws {
        buildBoxWithStagedCylinderOnTop()
        let arrow = app.descendants(matching: .any)["extrudeArrow"]
        XCTAssertTrue(arrow.exists, "extruding should select the extrusion and show its arrow")
        arrow.tap(); sleep(1)
        XCTAssertFalse(arrow.exists, "the tap should have reached the canvas and put the arrow away")
    }

    /// With the arrow still up, the new top face is directly tappable.
    @MainActor
    func testNewTopFaceIsSelectableWhileArrowIsShown() throws {
        buildBoxWithStagedCylinderOnTop()
        at(cx, cy).tap(); sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["extrudeArrow"].exists)
        app.buttons["Tool"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Face selected -- tap Sketch to draw on it."].exists)
        app.buttons["Sketch"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "Sketch should open straight onto the selected face")
    }

    /// Join on a staged body's face joins *that* body (Phase 6l), rather than
    /// the tip: both extrusions end up as the boolean's inputs, and nothing is
    /// left staged on its own.
    @MainActor
    func testJoinOnAStagedBodyJoinsThatBody() throws {
        buildBoxWithStagedCylinderOnTop()
        at(cx, cy).tap(); sleep(1)
        app.buttons["Tool"].tap(); sleep(1)
        app.buttons["Sketch"].tap(); sleep(1)
        app.buttons["Circle"].tap(); sleep(1)
        at(cx, cy).press(forDuration: 0.3, thenDragTo: at(cx + 32, cy)); sleep(1)
        at(cx - 15, cy).tap(); sleep(1) // between the centre point and the (foreshortened) outline
        app.buttons["Join"].tap(); sleep(1)
        app.buttons["Extrude and Join"].tap(); sleep(2)
        app.buttons["Extrusions"].tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Staged"].exists, "the cylinder should have been joined, not left staged")
        XCTAssertEqual(app.staticTexts.matching(identifier: "Join / Cut tool").count, 2)
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Boolean union"].exists, "the box (tip) should be untouched")
    }

    /// Undo with a sketch open on a body that the undo removes closes the
    /// sketch (Phase 6l) instead of leaving it pointing at a missing node.
    @MainActor
    func testUndoRemovingTheSketchedBodyClosesTheSketch() throws {
        buildBoxWithStagedCylinderOnTop()
        at(cx, cy).tap(); sleep(1)
        app.buttons["Tool"].tap(); sleep(1)
        app.buttons["Sketch"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
        // Undo is at the bottom of the scrolling rail -- off screen on a phone
        // until U2's top bar.
        app.scrollViews.containing(.button, identifier: "Box").firstMatch.swipeUp(); sleep(1)
        app.buttons["Undo"].tap(); sleep(2)
        XCTAssertFalse(app.buttons["Finish Sketch"].exists, "the sketch should have closed")
        XCTAssertTrue(app.staticTexts["Undo removed the body this sketch was drawn on, so the sketch was closed."].exists)
    }
}
