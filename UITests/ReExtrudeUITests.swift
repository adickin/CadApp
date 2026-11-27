import XCTest

/// Adam: "If I extrude text then click the text in the sketch again and
/// extrude it, it extrudes twice and doesn't change the previous extrude."
/// Extruding a shape again changes its extrusion.
final class ReExtrudeUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    @MainActor
    func testExtrudingTextAgainChangesItsExtrusion() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.useTool("cylinder", in: "create")
        app.done()
        let top = CGPoint(x: c.x, y: c.y - 110) // the framed cylinder's top face
        app.at(top.x, top.y).tap(); sleep(1)
        app.useTool("sketch", in: "sketch")
        app.buttons["Views"].tap(); sleep(1)
        app.buttons["Top"].tap(); sleep(2)
        app.useTool("rectangle", in: "sketch") // keeps the sketch open after the text goes
        app.at(c.x - 70, c.y - 25).press(forDuration: 0.3, thenDragTo: app.at(c.x + 70, c.y + 25)); sleep(1)
        app.useTool("text", in: "sketch")
        app.at(c.x, c.y + 75).tap(); sleep(1)
        app.at(600, 60).tap(); sleep(1)
        app.useTool("text", in: "sketch")             // put the pen down
        app.at(c.x, c.y + 75).tap(); sleep(1)       // the text
        let apply = app.buttons["extrude.apply"]
        XCTAssertTrue(apply.exists, "the text is selected")
        XCTAssertNotEqual(apply.label, "Update", "not built yet")
        apply.tap(); sleep(3)
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "the rectangle is still to do")

        app.at(600, 60).tap(); sleep(1)
        app.at(c.x, c.y + 75).tap(); sleep(1)       // the text again
        XCTAssertTrue(apply.exists, "the text is selected again")
        XCTAssertEqual(apply.label, "Update", "it's built: the button changes it")
        apply.tap(); sleep(3)

        app.showSidebar("History")
        let unions = app.staticTexts.matching(NSPredicate(format: "label == 'Boolean union'"))
        XCTAssertEqual(unions.count, 1, "one join, not two")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'failed' OR label CONTAINS 'error'")).firstMatch.exists)
    }
}
