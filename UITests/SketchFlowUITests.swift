import XCTest

/// ROADMAP.md Phase U4: the sketching flow.
final class SketchFlowUITests: XCTestCase {
    /// Double-tapping a flat face looks at it and opens a sketch on it, with
    /// Line armed: a drag straight away draws.
    @MainActor
    func testDoubleTapAFaceToSketchOnItWithLineArmed() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.addBox()
        app.at(700, 330).tap(); sleep(1) // clear the selection (and the Move that came with it)
        app.centre.doubleTap(); sleep(2)
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "a sketch should be open on the face")
        let c = XCUIApplication.centre
        app.at(c.x - 40, c.y).press(forDuration: 0.3, thenDragTo: app.at(c.x + 40, c.y)); sleep(1)
        XCTAssertTrue(app.dimensionLabels.firstMatch.exists, "Line is armed when a sketch opens")
    }

    /// A horizontal line gets an H glyph; tapping it selects the constraint,
    /// and Delete takes it off.
    @MainActor
    func testConstraintGlyphCanBeSelectedAndDeleted() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        let c = XCUIApplication.centre
        // Double-tap the ground grid: a sketch on Top (XY), looking straight
        // down, so screen-horizontal is the plane's X.
        app.centre.doubleTap(); sleep(2)
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
        app.at(c.x - 80, c.y + 40).press(forDuration: 0.3, thenDragTo: app.at(c.x + 80, c.y + 40)); sleep(1)
        let glyph = app.buttons["glyph"].firstMatch
        XCTAssertTrue(glyph.exists, "an inferred constraint shows a glyph once committed")
        let count = app.buttons.matching(identifier: "glyph").count
        glyph.tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["1 constraint"].exists)
        app.buttons["smart.deleteSketchItems"].tap(); sleep(1)
        XCTAssertEqual(app.buttons.matching(identifier: "glyph").count, count - 1)
    }

    /// Two lines that aren't parallel: the dimension is the angle between them.
    @MainActor
    func testTwoLinesGiveAnAngle() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        let c = XCUIApplication.centre
        app.centre.doubleTap(); sleep(2) // sketch on the grid, from straight above
        // Two separate strokes, the second steep; Line is one-shot, so re-arm it.
        let a1 = CGPoint(x: c.x - 150, y: c.y + 60), a2 = CGPoint(x: c.x - 30, y: c.y + 60)
        let b1 = CGPoint(x: c.x + 30, y: c.y + 60), b2 = CGPoint(x: c.x + 90, y: c.y - 40)
        app.at(a1.x, a1.y).press(forDuration: 0.3, thenDragTo: app.at(a2.x, a2.y)); sleep(1)
        app.useTool("line", in: "sketch")
        app.at(b1.x, b1.y).press(forDuration: 0.3, thenDragTo: app.at(b2.x, b2.y)); sleep(1)
        // A quarter of the way along each -- clear of the label at its middle.
        app.at(a1.x + (a2.x - a1.x) / 4, a1.y + (a2.y - a1.y) / 4).tap(); sleep(1)
        app.at(b1.x + (b2.x - b1.x) / 4, b1.y + (b2.y - b1.y) / 4).tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["2 lines"].exists)
        XCTAssertTrue(app.buttons["field.Angle"].exists, "two non-parallel lines give an angle")
        app.buttons["field.Angle"].tap(); sleep(1)
        for key in ["6", "0"] { app.buttons["key.\(key)"].tap() }
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertEqual(app.buttons["field.Angle"].value as? String, "60")
        XCTAssertTrue(app.buttons["60.0°"].exists, "the angle has its own label")
    }
}
