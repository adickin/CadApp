import XCTest

/// ROADMAP.md Phase U1: one selection, selection-based dimensions, and the
/// intent layer's input presets. Landscape points on the iPhone 17 Pro
/// simulator (874x402); the canvas centre lands on the default box's top face.
final class SelectionUITests: XCTestCase {
    private let cx: CGFloat = 367, cy: CGFloat = 201
    private var app: XCUIApplication!

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    @MainActor
    private func launch(preset: String = "Finger only") {
        app = XCUIApplication()
        app.launchArguments = ["-freshDocument"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        app.buttons["Info"].tap(); sleep(1)
        app.buttons[preset].tap(); sleep(1)
        app.buttons["Tool"].tap(); sleep(1)
    }

    @MainActor
    private func addBox() {
        app.buttons["Box"].tap(); sleep(1)
        app.buttons["Add Box"].tap(); sleep(2)
    }

    @MainActor
    private func selectionText() -> String {
        app.buttons["Info"].tap(); sleep(1)
        defer { app.buttons["Tool"].tap(); sleep(1) }
        return ["(none)", "Body 1", "Face of Body 1"].first { app.staticTexts[$0].exists } ?? "?"
    }

    /// Tap toggles a face in and out; a tap on empty canvas clears; a
    /// double-tap selects the face's body.
    @MainActor
    func testTapTogglesAndDoubleTapSelectsTheBody() throws {
        launch()
        addBox()
        XCTAssertEqual(selectionText(), "Body 1", "a new body is selected")
        at(560, 50).tap(); sleep(1) // empty canvas, top right of the model
        XCTAssertEqual(selectionText(), "(none)")
        at(cx, cy).tap(); sleep(1)
        XCTAssertEqual(selectionText(), "Face of Body 1")
        at(cx, cy).tap(); sleep(1)
        XCTAssertEqual(selectionText(), "(none)", "tapping the selected face takes it out")
        at(cx, cy).doubleTap(); sleep(1)
        XCTAssertEqual(selectionText(), "Body 1")
    }

    /// No Dimension mode: one edge of a rectangle gives its length; two
    /// corner points give the distance between them.
    @MainActor
    func testDimensionFollowsTheSelection() throws {
        launch()
        app.buttons["Sketch"].tap(); sleep(1)
        app.buttons["Top (XY)"].tap(); sleep(1)
        app.buttons["Rect"].tap(); sleep(1)
        at(cx - 60, cy - 40).press(forDuration: 0.3, thenDragTo: at(cx + 60, cy + 40)); sleep(1)
        XCTAssertFalse(app.textFields["Length"].exists)

        // A point on the rectangle's left edge, well away from its corners
        // (the plane is seen at an angle, so screen positions are approximate:
        // find the edge by its dimension label instead of guessing).
        let labels = app.buttons.matching(NSPredicate(format: "label MATCHES '[0-9.]+'"))
        XCTAssertGreaterThanOrEqual(labels.count, 2, "a rectangle shows its two side lengths")
        labels.element(boundBy: 0).tap(); sleep(1)
        XCTAssertTrue(app.textFields["Length"].exists, "a selected line shows its length")
        XCTAssertTrue(app.buttons["Horizontal"].exists, "and suggests constraints for it")

        at(560, 50).tap(); sleep(1) // empty canvas clears the sketch selection
        XCTAssertFalse(app.textFields["Length"].exists)
        XCTAssertFalse(app.buttons["Horizontal"].exists)
    }

    /// Touch + Pen: fingers navigate, so a one-finger drag with Line armed
    /// orbits instead of drawing. Finger only: the same drag draws.
    @MainActor
    func testPresetDecidesWhetherAFingerDraws() throws {
        for (preset, draws) in [("Touch + Pen", false), ("Finger only", true)] {
            launch(preset: preset)
            app.buttons["Sketch"].tap(); sleep(1)
            app.buttons["Top (XY)"].tap(); sleep(1)
            app.buttons["Line"].tap(); sleep(1)
            at(cx - 50, cy).press(forDuration: 0.3, thenDragTo: at(cx + 50, cy + 20)); sleep(1)
            let lineLabel = app.buttons.matching(NSPredicate(format: "label MATCHES '[0-9.]+'")).firstMatch
            XCTAssertEqual(lineLabel.exists, draws, "\(preset): a one-finger drag should \(draws ? "" : "not ")draw")
            app.terminate()
        }
    }
}
