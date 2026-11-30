import XCTest

/// Adam: "add a body, add a text on top and extrude it, finish the sketch,
/// go into the Outliner and try to reopen the sketch -- I can't."
final class ReopenSketchUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    @MainActor
    func testReopenATextSketchOnAFaceFromTheOutliner() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.useTool("cylinder", in: "create")
        app.done()
        app.at(c.x, c.y - 110).tap(); sleep(1) // the cylinder's top face
        app.useTool("sketch", in: "sketch")
        app.buttons["Views"].tap(); sleep(1)
        app.buttons["Top"].tap(); sleep(2)
        app.useTool("text", in: "sketch")
        app.at(c.x, c.y + 75).tap(); sleep(1)   // off the centre, where the cylinder's centre point is
        app.tapClear()
        app.at(c.x, c.y + 65).tap(); sleep(1)   // the letters, above its baseline
        app.buttons["extrude.apply"].tap(); sleep(3)
        if app.buttons["Finish Sketch"].exists { app.buttons["Finish Sketch"].tap(); sleep(2) }
        XCTAssertFalse(app.buttons["Finish Sketch"].exists, "the sketch is closed")

        app.showSidebar("Outliner")
        let edit = app.buttons["Edit Sketch 1"]
        XCTAssertTrue(edit.exists, "the sketch is listed")
        XCTAssertTrue(edit.isEnabled, "and can be opened")
        edit.tap(); sleep(2)
        XCTAssertTrue(app.staticTexts["Editing Sketch"].exists, "the sketch is open again")
        XCTAssertTrue(app.buttons["Update"].exists)
    }
}
