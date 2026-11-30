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
        app.tapClear() // put the keyboard away (empty canvas off the text)
        app.at(c.x, c.y - 10).tap(); sleep(1) // the letters again (its baseline is its box's bottom side)
        XCTAssertTrue(app.textFields["text.string"].exists, "a tap on the letters selects the text")
        XCTAssertTrue(app.descendants(matching: .any)["regionArrow"].exists, "and offers to extrude it")
        app.buttons["extrude.apply"].tap(); sleep(3)
        // Round 3: all its text extruded, the sketch closes by itself -- and
        // the extrusion's distance is there to change (it wasn't).
        XCTAssertFalse(app.buttons["Finish Sketch"].exists, "the sketch closed")
        XCTAssertTrue(app.descendants(matching: .any)["extrudeArrow"].exists, "the extrusion's arrow")
        app.buttons["field.Distance"].tap(); sleep(1)
        app.buttons["key.4"].tap()
        app.buttons["numpad.set"].tap(); sleep(3)
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Extrude face, 4.0"].exists, "the distance changed")
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists, "the text is a body")
        XCTAssertFalse(app.buttons["Body 2"].exists, "one body for the whole word")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'failed' OR label CONTAINS 'error'")).firstMatch.exists)
    }

    /// Round 3 (Adam: "the text 10 mm from an edge"): text hangs off a point;
    /// selected with a line, its distance from the line is a dimension.
    @MainActor
    func testTextDistanceFromALine() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.at(c.x - 120, c.y - 60).press(forDuration: 0.3, thenDragTo: app.at(c.x + 120, c.y - 60)); sleep(1)
        app.useTool("text", in: "sketch")
        app.at(c.x, c.y + 40).tap(); sleep(1)
        XCTAssertTrue(app.textFields["text.string"].exists)
        app.at(c.x - 90, c.y - 60).tap(); sleep(1) // the line joins the selection
        XCTAssertTrue(app.staticTexts["1 text, 1 line"].exists)
        let field = app.buttons["field.Distance"]
        XCTAssertTrue(field.exists, "a text and a line give a distance")
        field.tap(); sleep(1)
        for key in ["1", "0"] { app.buttons["key.\(key)"].tap() }
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertEqual(app.buttons["field.Distance"].value as? String, "10")
        XCTAssertTrue(app.buttons["10.0"].exists, "a dimension label for it")
    }

    /// Holding a tool explains it, and doesn't start it.
    @MainActor
    func testHoldingAToolExplainsIt() throws {
        let app = XCUIApplication.launchFresh()
        app.buttons["rail.measure"].press(forDuration: 1.0); sleep(1)
        XCTAssertTrue(app.descendants(matching: .any)["toolHelp.measure"].exists, "its help card")
        XCTAssertFalse(app.buttons["panel.done"].exists, "and Measure didn't start")
    }

    /// Inches throughout when the setting says so; the model stays in mm.
    @MainActor
    func testInchUnits() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-freshDocument", "-freshSettings", "-lengthUnit", "in"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        app.useTool("box", in: "create")
        XCTAssertEqual(app.buttons["field.Height (Z)"].value as? String, "0.7874", "20 mm, in inches")
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Box 1.57\u{00D7}1.18\u{00D7}0.79"].exists)
        XCTAssertTrue(app.staticTexts["gridStep"].label.hasPrefix("Units: inches"), app.staticTexts["gridStep"].label)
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
