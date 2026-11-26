import XCTest

/// ROADMAP.md Phase U5: drag glyphs -- push/pull a face, extrude a sketch
/// region by dragging (out joins, in cuts on a face).
final class PushPullUITests: XCTestCase {
    /// Push/Pull on a flat face: an arrow beside the face, not on it; a
    /// typed distance pushes, a negative pulls. (Since U13 selecting the face
    /// alone doesn't start it.)
    @MainActor
    func testPushAndPullAFace() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.centre.tap(); sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["pushPullArrow"].exists, "selecting only selects")
        app.useTool("pushPull", in: "modify")
        let arrow = app.descendants(matching: .any)["pushPullArrow"]
        XCTAssertTrue(arrow.exists, "a selected flat face shows the push/pull arrow")
        XCTAssertFalse(arrow.frame.contains(XCUIApplication.centre), "the arrow sits off the face it drives")

        app.buttons["pushPullArrow.value"].tap(); sleep(1)
        app.buttons["key.5"].tap()
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertEqual(app.buttons["pushPullArrow.value"].label, "5.0")

        app.buttons["pushPullArrow.value"].tap(); sleep(1)
        for key in ["back", "minus", "3"] { app.buttons["key.\(key)"].tap() }
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertEqual(app.buttons["pushPullArrow.value"].label, "-3.0", "the same step, now a pull")

        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Pull face 3.0"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 2, "box + one push/pull step")
    }

    /// Dragging the push/pull arrow changes the distance live.
    @MainActor
    func testDraggingThePushPullArrow() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.centre.tap(); sleep(1)
        app.useTool("pushPull", in: "modify")
        let arrow = app.descendants(matching: .any)["pushPullArrow"]
        XCTAssertTrue(arrow.exists)
        let start = arrow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -40))); sleep(2)
        let value = Double(app.buttons["pushPullArrow.value"].label) ?? 0
        XCTAssertGreaterThan(value, 0.5, "dragging up the top face's arrow pushes it out")
    }

    /// A circle on the box's top face, dragged out, joins the box; dragged
    /// in instead, cuts it (Auto).
    @MainActor
    func testDraggingARegionOutJoinsAndInCuts() throws {
        for (dy, expect) in [(CGFloat(-40), "Join"), (CGFloat(40), "Cut")] {
            let app = XCUIApplication.launchFresh()
            let c = XCUIApplication.centre
            app.addBox()
            app.centre.tap(); sleep(1)
            app.useTool("sketch", in: "sketch")
            app.useTool("circle", in: "sketch")
            app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 45, c.y)); sleep(1)
            app.at(c.x - 15, c.y + 10).tap(); sleep(1)
            let arrow = app.descendants(matching: .any)["regionArrow"]
            XCTAssertTrue(arrow.exists, "a selected region shows the extrude arrow")
            let start = arrow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy))); sleep(2)
            XCTAssertFalse(app.buttons["Finish Sketch"].exists, "its only region extruded, the sketch closes")
            app.showSidebar("Outliner")
            XCTAssertTrue(app.buttons["Body 1"].exists)
            XCTAssertFalse(app.buttons[expect].exists, "\(expect): merged into Body 1, not a body of its own")
            XCTAssertFalse(app.buttons["Body 2"].exists)
            app.buttons["History"].tap(); sleep(1)
            XCTAssertTrue(app.staticTexts[expect == "Join" ? "Boolean union" : "Boolean subtract"].exists)
            app.terminate()
        }
    }
}
