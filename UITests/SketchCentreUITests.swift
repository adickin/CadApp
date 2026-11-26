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
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 110, c.y)); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x + 20, c.y + 20).press(forDuration: 0.3, thenDragTo: app.at(c.x + 80, c.y + 60)); sleep(1)
        app.at(c.x + 50, c.y + 40).tap(); sleep(1)  // inside the rectangle: the shape
        app.at(c.x, c.y - 110).tap(); sleep(1)      // on the circle
        XCTAssertTrue(app.staticTexts["1 shape, 1 circle"].exists)
        XCTAssertTrue(app.buttons["smart.centre"].exists, "a shape and a circle offer Centre")
        app.buttons["smart.centre"].tap(); sleep(2)
        app.at(700, 330).tap(); sleep(1)            // clear the selection
        app.at(c.x - 20, c.y + 15).tap(); sleep(1)   // inside the centred rectangle, clear of the centre point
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
}
