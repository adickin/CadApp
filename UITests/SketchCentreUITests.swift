import XCTest

/// ROADMAP.md U13 round 4 (Adam: "make the rectangle centred on the middle
/// of the cylinder -- I can't find the button"): Centre, and a rectangle
/// drawn from its centre.
final class SketchCentreUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    /// A rectangle drawn off to the side, then a shape and a circle selected:
    /// the Smart menu offers Centre, and afterwards the circle's centre is
    /// inside the rectangle.
    @MainActor
    func testCentreARectangleOnACircle() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 150, c.y)); sleep(1)
        app.useTool("rectangle", in: "sketch")
        // Big enough that, centred, a tap inside is clear of its corners.
        app.at(c.x + 20, c.y + 10).press(forDuration: 0.3, thenDragTo: app.at(c.x + 120, c.y + 80)); sleep(1)
        app.at(c.x + 70, c.y + 45).tap(); sleep(1)  // inside the rectangle: the shape
        app.at(c.x - 150, c.y).tap(); sleep(1)      // on the circle
        XCTAssertTrue(app.staticTexts["1 shape, 1 circle"].exists)
        XCTAssertTrue(app.buttons["smart.centre"].exists, "a shape and a circle offer Centre")
        app.buttons["smart.centre"].tap(); sleep(2)
        app.at(700, 330).tap(); sleep(1)            // clear the selection
        app.at(c.x - 25, c.y - 15).tap(); sleep(1)   // inside the centred rectangle, clear of the centre point
        XCTAssertTrue(app.staticTexts["1 shape"].exists, "the rectangle now sits over the circle's centre")
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons["constraint.Centred"].exists)
    }

    /// Rectangle, Centre form, dragged out from a circle's centre: held
    /// centred on it.
    @MainActor
    func testARectangleFromACircleCentreStaysCentred() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 110, c.y)); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.buttons["Centre"].tap(); sleep(1)
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 50, c.y + 30)); sleep(1)
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons["constraint.Centred"].exists, "held on the circle's centre")
    }

    /// Round 6 (Adam: "text 15mm above the rectangle -- line it up with it
    /// but not centred on it"): text, then the rectangle, Line Up Vertically.
    @MainActor
    func testLineTextUpAboveACentredRectangle() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        // The text first: with more tools used the rail scrolls Text away.
        app.useTool("text", in: "sketch")
        app.at(c.x + 45, c.y - 60).tap(); sleep(1)
        app.tapClear()              // the keyboard away
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 110, c.y)); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x + 20, c.y + 20).press(forDuration: 0.3, thenDragTo: app.at(c.x + 80, c.y + 60)); sleep(1)
        app.at(c.x + 50, c.y + 40).tap(); sleep(1)
        app.at(c.x, c.y - 110).tap(); sleep(1)
        app.buttons["smart.centre"].tap(); sleep(2)
        app.at(700, 330).tap(); sleep(1)
        app.at(c.x + 45, c.y - 70).tap(); sleep(1)   // the letters, above the baseline
        app.at(c.x - 20, c.y + 15).tap(); sleep(1)   // then the rectangle
        let lineUp = app.buttons["smart.lineUpVertical"]
        XCTAssertTrue(lineUp.exists, "text and a shape offer Line Up Vertically")
        lineUp.tap(); sleep(2)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'conflicts' OR label CONTAINS 'no middle'")).firstMatch.exists)
        app.at(700, 330).tap(); sleep(1)
        app.at(c.x, c.y - 70).tap(); sleep(1)        // where the text is now: straight above the centre
        XCTAssertTrue(app.textFields["text.string"].exists, "the text moved over, still above")
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons["constraint.Lined up vertically"].exists)
        XCTAssertTrue(app.buttons["constraint.Centred"].exists, "the rectangle stays centred")
    }

    /// Round 6 (Adam: "a point I line up with something, then line
    /// something else up with it"): a point level with a circle's centre,
    /// then a rectangle centred on the point.
    @MainActor
    func testAPointLinedUpThenARectangleCentredOnIt() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 60, c.y)); sleep(1)
        app.useTool("point", in: "sketch")
        app.at(c.x + 160, c.y + 50).tap(); sleep(1)
        app.useTool("point", in: "sketch")           // the pen down
        app.at(700, 330).tap(); sleep(1)
        app.at(c.x + 160, c.y + 50).tap(); sleep(1)  // the point
        app.at(c.x, c.y - 60).tap(); sleep(1)        // then the circle
        app.buttons["smart.lineUpHorizontal"].tap(); sleep(2)
        app.at(700, 330).tap(); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x + 120, c.y - 100).press(forDuration: 0.3, thenDragTo: app.at(c.x + 180, c.y - 60)); sleep(1)
        app.at(c.x + 150, c.y - 80).tap(); sleep(1)  // inside it
        app.at(c.x + 160, c.y).tap(); sleep(1)       // the point, moved level with the centre
        let centre = app.buttons["smart.centre"]
        XCTAssertTrue(centre.exists, "a shape and the point offer Centre")
        centre.tap(); sleep(2)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'conflicts' OR label CONTAINS 'no middle'")).firstMatch.exists)
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons["constraint.Lined up horizontally"].exists)
        XCTAssertTrue(app.buttons["constraint.Centred"].exists)
    }
}
