import XCTest

/// ROADMAP.md Phase U6: bodies instead of staging.
final class BodiesUITests: XCTestCase {
    private var app: XCUIApplication!

    @MainActor
    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-freshDocument"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
    }

    @MainActor
    private func addBox() {
        app.buttons["Box"].tap(); sleep(1)
        app.buttons["Add Box"].tap(); sleep(2)
    }

    /// Selects Body 1 then Body 2 from the Features list (the new box is
    /// selected after Add, so it's dropped first) -- selection order makes
    /// Body 1 the target (ROADMAP.md Phase U1).
    @MainActor
    private func selectBothBodiesAndUnion() {
        app.buttons["Features"].tap(); sleep(1)
        app.buttons["Body 2"].tap(); sleep(1)
        app.buttons["Body 1"].tap(); sleep(1)
        app.buttons["Body 2"].tap(); sleep(1)
        // The rail scrolls on a phone until U2's layout; Union is below the fold.
        app.scrollViews.containing(.button, identifier: "Box").firstMatch.swipeUp(); sleep(1)
        app.buttons["Union"].firstMatch.tap(); sleep(2)
    }

    /// Two boxes are two bodies; combining them leaves one.
    @MainActor
    func testTwoBoxesCombineIntoOneBody() throws {
        launch()
        addBox()
        addBox()
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Body 1"].exists)
        XCTAssertTrue(app.buttons["Body 2"].exists)

        selectBothBodiesAndUnion()
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Body 1"].exists)
        XCTAssertFalse(app.buttons["Body 2"].exists, "Body 2 is now part of Body 1")
        XCTAssertTrue(app.staticTexts["Boolean union"].exists)
    }

    /// Removing the boolean gives the merged body back; hiding keeps it listed.
    @MainActor
    func testRemovingTheBooleanGivesTheBodyBack() throws {
        launch()
        addBox()
        addBox()
        selectBothBodiesAndUnion()
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertFalse(app.buttons["Body 2"].exists)
        // The boolean is Body 1's second step: its row's remove button.
        app.buttons.matching(identifier: "Remove step").element(boundBy: 1).tap(); sleep(2)
        XCTAssertTrue(app.buttons["Body 2"].exists, "the tool body comes back")

        app.buttons["Hide Body 2"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Show Body 2"].exists)
    }
}
