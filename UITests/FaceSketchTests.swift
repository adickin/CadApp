import XCTest

/// ROADMAP.md Phase 6l: "if I extrude a face I can't select an extruded face
/// and then draw on top of it". The first body is framed on screen (U2), and
/// from the iso view the canvas centre lands on its top face; the cylinder
/// extruded from there has its top face about 55pt higher on screen (its side
/// is what's at the centre).
final class FaceSketchTests: XCTestCase {
    private var app: XCUIApplication!

    private var cylinderTop: XCUICoordinate {
        app.at(XCUIApplication.centre.x, XCUIApplication.centre.y - 55)
    }

    /// Box, then a circle sketched on its top face and extruded as a New Body
    /// (under More since U13) -- a second body, "Body 2" (ROADMAP.md Phase U6).
    @MainActor
    private func buildBoxWithCylinderBodyOnTop() {
        app = XCUIApplication.launchFresh()
        let c = XCUIApplication.centre
        app.addBox()
        app.centre.tap(); sleep(1) // the box was selected whole; this picks its top face
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "a selected flat face is sketched on straight away")
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 45, c.y)); sleep(1)
        app.at(c.x - 15, c.y + 10).tap(); sleep(1) // inside the circle: select its region
        app.buttons["More"].tap(); sleep(1) // a popover on iPhone
        app.buttons["New Body"].tap(); sleep(1) // Auto would join it to the box (U5)
        app.at(600, 60).tap(); sleep(1) // close the popover
        app.buttons["extrude.apply"].tap(); sleep(2)
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 2"].exists, "the extrusion should be a body of its own")
        app.buttons["Hide sidebar"].tap(); sleep(1)
    }

    @MainActor
    func testCanSketchOnTopOfAnExtrudedBody() throws {
        buildBoxWithCylinderBodyOnTop()
        cylinderTop.tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Face of Body 2"].exists, "the extruded body's top face should be selectable")
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "a sketch should be open on the new face")
    }

    /// Tapping the extrude arrow without dragging goes through to the canvas.
    /// Only a canvas tap puts the arrow away, so the arrow vanishing is the
    /// proof; before 6l the arrow swallowed the tap and stayed up.
    @MainActor
    func testTappingTheExtrudeArrowReachesTheCanvas() throws {
        buildBoxWithCylinderBodyOnTop()
        // Opening the sidebar and closing it again doesn't touch the arrow.
        let arrow = app.descendants(matching: .any)["extrudeArrow"]
        XCTAssertTrue(arrow.exists, "extruding should select the extrusion and show its arrow")
        arrow.tap(); sleep(1)
        XCTAssertFalse(arrow.exists, "the tap should have reached the canvas and put the arrow away")
    }

    /// With the arrow still up, the new top face is directly tappable.
    @MainActor
    func testNewTopFaceIsSelectableWhileArrowIsShown() throws {
        buildBoxWithCylinderBodyOnTop()
        cylinderTop.tap(); sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["extrudeArrow"].exists)
        XCTAssertTrue(app.staticTexts["Face of Body 2"].exists)
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "Sketch should open straight onto the selected face")
    }

    /// Join on the second body's face joins *that* body (Phase 6l), rather
    /// than the first one.
    @MainActor
    func testJoinOnTheSecondBodyJoinsThatBody() throws {
        buildBoxWithCylinderBodyOnTop()
        let c = XCUIApplication.centre
        cylinderTop.tap(); sleep(1)
        app.useTool("sketch", in: "sketch")
        app.useTool("circle", in: "sketch")
        let top = CGPoint(x: c.x, y: c.y - 55)
        app.at(top.x, top.y).press(forDuration: 0.3, thenDragTo: app.at(top.x + 35, top.y)); sleep(1)
        // Inside the circle, clear of its centre point (12pt grab radius) and
        // its outline (10pt hit radius).
        app.at(top.x - 20, top.y).tap(); sleep(1)
        // "More: new body" -- the last extrude's choice carries over, and the
        // button says so.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More'")).firstMatch.tap(); sleep(1)
        app.buttons["Join"].tap(); sleep(1)
        app.at(600, 60).tap(); sleep(1) // close the popover
        app.buttons["Extrude and Join"].tap(); sleep(2)
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists)
        XCTAssertTrue(app.buttons["Body 2"].exists)
        XCTAssertFalse(app.buttons["Body 3"].exists, "nothing should be left as a body of its own")
        app.buttons["History"].tap(); sleep(1)
        XCTAssertEqual(app.staticTexts.matching(identifier: "Boolean union").count, 1)
    }

    /// Adam (U13): "make a box, start a sketch on top, draw, change it, hit
    /// undo -- it removes the whole box". With a sketch open, Undo steps
    /// back through the sketch's own edits and never past where it opened.
    @MainActor
    func testUndoInASketchUndoesTheSketchNotTheBody() throws {
        buildBoxWithCylinderBodyOnTop()
        cylinderTop.tap(); sleep(1)
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
        XCTAssertFalse(app.buttons["Undo"].isEnabled, "nothing drawn yet: nothing to undo in this sketch")
        let c = XCUIApplication.centre
        app.useTool("circle", in: "sketch")
        app.at(c.x, c.y - 55).press(forDuration: 0.3, thenDragTo: app.at(c.x + 30, c.y - 55)); sleep(1)
        XCTAssertTrue(app.dimensionLabels.firstMatch.exists, "a circle")
        app.buttons["Undo"].tap(); sleep(1)
        XCTAssertFalse(app.dimensionLabels.firstMatch.exists, "the circle is undone")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "the sketch is still open")
        app.buttons["Redo"].tap(); sleep(1)
        XCTAssertTrue(app.dimensionLabels.firstMatch.exists, "and redone")
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 2"].exists, "the body under the sketch is untouched")
    }
}
