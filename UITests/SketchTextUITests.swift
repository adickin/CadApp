import XCTest

/// ROADMAP.md U13: text in a sketch, as real geometry -- placed with the Text
/// tool, edited in its panel, set along a circle, extruded in one step.
final class SketchTextUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    /// Clears a text field and types `text`.
    @MainActor
    private func retype(_ field: XCUIElement, _ text: String) {
        field.tap(); sleep(1)
        let current = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2) + text)
        sleep(1)
    }

    /// Tap with Text armed: a block appears, selected, with its panel; its
    /// words change; Extrude makes one body of every letter.
    @MainActor
    func testPlaceEditAndExtrudeText() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("text", in: "sketch")
        XCTAssertTrue(app.staticTexts["Tap where the text goes."].exists)
        app.centre.tap(); sleep(1)
        let field = app.textFields["text.string"]
        XCTAssertTrue(field.exists, "the new text is selected, its panel open")
        XCTAssertEqual(field.value as? String, "Text")
        XCTAssertTrue(app.staticTexts["1 text"].exists)
        retype(field, "CAD")
        XCTAssertEqual(field.value as? String, "CAD")
        app.at(600, 60).tap(); sleep(1) // put the keyboard away (empty canvas off the text)
        app.centre.tap(); sleep(1)      // the text again
        XCTAssertTrue(app.textFields["text.string"].exists, "a tap on the letters selects the text")
        XCTAssertTrue(app.descendants(matching: .any)["regionArrow"].exists, "and offers to extrude it")
        app.buttons["extrude.apply"].tap(); sleep(3)
        app.buttons["Finish Sketch"].tap(); sleep(2)
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists, "the text is a body")
        XCTAssertFalse(app.buttons["Body 2"].exists, "one body for the whole word")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'failed' OR label CONTAINS 'error'")).firstMatch.exists)
    }

    /// With a circle selected, Text sets the text along it -- outside, or
    /// inside -- and Undo takes it away again, leaving the circle.
    @MainActor
    func testTextAlongACircle() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 80, c.y)); sleep(1)
        app.at(c.x, c.y - 80).tap(); sleep(1) // on the circle
        XCTAssertTrue(app.staticTexts["1 circle"].exists)
        XCTAssertTrue(app.buttons["smart.text"].exists, "a circle offers Text")
        app.buttons["smart.text"].tap(); sleep(1)
        XCTAssertTrue(app.textFields["text.string"].exists, "text along the circle, selected")
        XCTAssertTrue(app.buttons["Outside"].exists)
        app.buttons["Inside"].tap(); sleep(1)
        XCTAssertTrue(app.textFields["text.string"].exists, "still selected after moving inside")
        app.buttons["Undo"].tap(); sleep(1) // inside -> outside
        app.buttons["Undo"].tap(); sleep(1) // the text goes
        XCTAssertFalse(app.textFields["text.string"].exists)
        XCTAssertTrue(app.dimensionLabels.firstMatch.exists, "the circle stays")
    }
}
