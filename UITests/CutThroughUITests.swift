import XCTest

/// ROADMAP.md U13 round 5 (Adam: "a cylinder, a rectangle centred on top,
/// text above it -- how do I cut the rectangle as a hole through it? Cut
/// doesn't seem to work"): Cut Through, one tap.
final class CutThroughUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    @MainActor
    func testCutARectangleThroughACylinderWithTextBeside() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.useTool("cylinder", in: "create")
        app.done()
        let top = CGPoint(x: c.x, y: c.y - 110) // the framed cylinder's top face
        app.at(top.x, top.y).tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Face of Body 1"].exists, "the top face")
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
        app.buttons["Views"].tap(); sleep(1)
        app.buttons["Top"].tap(); sleep(2) // straight down onto the face
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 70, c.y - 25).press(forDuration: 0.3, thenDragTo: app.at(c.x + 70, c.y + 25)); sleep(1)
        app.useTool("text", in: "sketch")
        app.at(c.x, c.y + 75).tap(); sleep(1)
        app.tapClear()               // clear the selection
        app.at(c.x + 35, c.y - 10).tap(); sleep(1) // inside the rectangle, clear of its glyphs
        XCTAssertTrue(app.staticTexts["1 shape"].exists)
        app.buttons["extrude.result"].tap(); sleep(1) // the result drop-down
        let through = app.buttons["extrude.cutThrough"]
        XCTAssertTrue(through.exists, "a shape on a face offers Cut Through")
        through.tap(); sleep(3)
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "the text is still to do: the sketch stays open")
        XCTAssertFalse(app.descendants(matching: .any)["extrudeArrow"].exists, "a through cut has no depth to drag")
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Boolean subtract"].exists, "cut from the cylinder")
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists)
        XCTAssertFalse(app.buttons["Body 2"].exists, "the cutter isn't a body of its own")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'failed' OR label CONTAINS 'error'")).firstMatch.exists)
    }
}
