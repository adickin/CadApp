import XCTest

/// ROADMAP.md Phase U1: one selection, selection-based dimensions, and the
/// intent layer's input presets. The selection bar (U2) names the selection.
final class SelectionUITests: XCTestCase {
    /// Tap toggles a face in and out; a tap on empty canvas clears; Select
    /// Body selects upward. (A finger double-tap on a *flat* face opens a
    /// sketch there since U4 -- `SketchFlowUITests`.)
    @MainActor
    func testTapTogglesAndSelectBodyGoesUpward() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "a new body is selected")
        XCTAssertTrue(app.buttons["smart.move"].exists, "the Smart menu offers its tools")
        XCTAssertTrue(app.staticTexts["Move"].exists, "and Move, its default, has started (UI doc SS4)")
        app.at(700, 330).tap(); sleep(1) // empty canvas, lower right of the model
        XCTAssertFalse(app.staticTexts["Body 1"].exists)
        app.centre.tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Face of Body 1"].exists)
        XCTAssertFalse(app.staticTexts["Move"].exists, "an auto-started Move ends when a face is picked instead")
        app.centre.tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Face of Body 1"].exists, "tapping the selected face takes it out")
        app.centre.tap(); sleep(1)
        app.buttons["smart.selectBody"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "Select Body selects the whole body")
    }

    /// No Dimension mode: a rectangle edge, picked by its label, gives its
    /// length and suggests constraints; an empty tap clears it.
    @MainActor
    func testDimensionFollowsTheSelection() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        let c = XCUIApplication.centre
        app.useTool("sketch", in: "sketch")
        app.buttons["Top (XY)"].tap(); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 60, c.y - 40).press(forDuration: 0.3, thenDragTo: app.at(c.x + 60, c.y + 40)); sleep(1)
        XCTAssertFalse(app.buttons["field.Length"].exists)

        let labels = app.dimensionLabels
        XCTAssertGreaterThanOrEqual(labels.count, 2, "a rectangle shows its two side lengths")
        labels.element(boundBy: 0).tap(); sleep(1)
        XCTAssertTrue(app.buttons["field.Length"].exists, "a selected line shows its length")
        XCTAssertTrue(app.buttons["smart.horizontal"].exists, "and the Smart menu suggests constraints for it")

        // ROADMAP.md Phase U3: the numpad takes arithmetic and units.
        app.buttons["field.Length"].tap(); sleep(1)
        for key in ["2", "5", "plus", "5"] { app.buttons["key.\(key)"].tap() }
        XCTAssertEqual(app.staticTexts["numpad.result"].label, "= 30 mm")
        app.buttons["key.cm"].tap()
        XCTAssertEqual(app.staticTexts["numpad.result"].label, "= 75 mm", "25 + 5cm")
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertEqual(app.buttons["field.Length"].value as? String, "75")

        app.at(700, 330).tap(); sleep(1) // empty canvas clears the sketch selection
        XCTAssertFalse(app.buttons["field.Length"].exists)
        XCTAssertFalse(app.buttons["smart.horizontal"].exists)
    }

    /// Touch + Pen: fingers navigate, so a one-finger drag with Line armed
    /// orbits instead of drawing. Finger only: the same drag draws.
    @MainActor
    func testPresetDecidesWhetherAFingerDraws() throws {
        for (preset, draws) in [("touchAndPen", false), ("fingerOnly", true)] {
            let app = XCUIApplication.launchFresh(preset: preset)
            let c = XCUIApplication.centre
            app.useTool("sketch", in: "sketch")
            app.buttons["Top (XY)"].tap(); sleep(1) // Line is armed when a sketch opens (U4)
            app.at(c.x - 50, c.y).press(forDuration: 0.3, thenDragTo: app.at(c.x + 50, c.y + 20)); sleep(1)
            XCTAssertEqual(app.dimensionLabels.firstMatch.exists, draws,
                           "\(preset): a one-finger drag should \(draws ? "" : "not ")draw")
            app.terminate()
        }
    }
}
