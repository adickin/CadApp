import XCTest

/// ROADMAP.md Phase U1: one selection, selection-based dimensions, and the
/// intent layer's input presets. The selection bar (U2) names the selection.
final class SelectionUITests: XCTestCase {
    /// Tap toggles a face in and out; a tap on empty canvas clears; a
    /// double-tap selects the face's body.
    @MainActor
    func testTapTogglesAndDoubleTapSelectsTheBody() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "a new body is selected")
        app.at(700, 330).tap(); sleep(1) // empty canvas, lower right of the model
        XCTAssertFalse(app.staticTexts["Body 1"].exists)
        app.centre.tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Face of Body 1"].exists)
        app.centre.tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Face of Body 1"].exists, "tapping the selected face takes it out")
        app.centre.doubleTap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "double-tap selects the whole body")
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
        XCTAssertFalse(app.textFields["Length"].exists)

        let labels = app.dimensionLabels
        XCTAssertGreaterThanOrEqual(labels.count, 2, "a rectangle shows its two side lengths")
        labels.element(boundBy: 0).tap(); sleep(1)
        XCTAssertTrue(app.textFields["Length"].exists, "a selected line shows its length")
        XCTAssertTrue(app.buttons["Horizontal"].exists, "and suggests constraints for it")

        app.at(700, 330).tap(); sleep(1) // empty canvas clears the sketch selection
        XCTAssertFalse(app.textFields["Length"].exists)
        XCTAssertFalse(app.buttons["Horizontal"].exists)
    }

    /// Touch + Pen: fingers navigate, so a one-finger drag with Line armed
    /// orbits instead of drawing. Finger only: the same drag draws.
    @MainActor
    func testPresetDecidesWhetherAFingerDraws() throws {
        for (preset, draws) in [("touchAndPen", false), ("fingerOnly", true)] {
            let app = XCUIApplication.launchFresh(preset: preset)
            let c = XCUIApplication.centre
            app.useTool("sketch", in: "sketch")
            app.buttons["Top (XY)"].tap(); sleep(1)
            app.useTool("line", in: "sketch")
            app.at(c.x - 50, c.y).press(forDuration: 0.3, thenDragTo: app.at(c.x + 50, c.y + 20)); sleep(1)
            XCTAssertEqual(app.dimensionLabels.firstMatch.exists, draws,
                           "\(preset): a one-finger drag should \(draws ? "" : "not ")draw")
            app.terminate()
        }
    }
}
