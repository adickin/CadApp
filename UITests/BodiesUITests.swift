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

    /// Two boxes are two bodies; combining them leaves one.
    @MainActor
    func testTwoBoxesCombineIntoOneBody() throws {
        launch()
        addBox()
        addBox()
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists)
        XCTAssertTrue(app.staticTexts["Body 2"].exists)

        // The rail scrolls on a phone until U2's layout; Combine is below the fold.
        app.scrollViews.containing(.button, identifier: "Box").firstMatch.swipeUp(); sleep(1)
        app.buttons["Combine"].firstMatch.tap(); sleep(1)
        app.buttons["Union"].tap()
        app.buttons["combineApply"].tap(); sleep(2)
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists)
        XCTAssertFalse(app.staticTexts["Body 2"].exists, "Body 2 is now part of Body 1")
        XCTAssertTrue(app.staticTexts["Boolean union"].exists)
    }

    /// Hiding a body keeps it in the list, and removing the boolean gives the
    /// merged body back.
    @MainActor
    func testRemovingTheBooleanGivesTheBodyBack() throws {
        launch()
        addBox()
        addBox()
        // The rail scrolls on a phone until U2's layout; Combine is below the fold.
        app.scrollViews.containing(.button, identifier: "Box").firstMatch.swipeUp(); sleep(1)
        app.buttons["Combine"].firstMatch.tap(); sleep(1)
        app.buttons["combineApply"].tap(); sleep(2)
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Body 2"].exists)
        // The boolean is Body 1's second step: its row's remove button.
        app.buttons.matching(identifier: "Remove step").element(boundBy: 1).tap(); sleep(2)
        XCTAssertTrue(app.staticTexts["Body 2"].exists, "the tool body comes back")

        app.buttons["Hide Body 2"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Show Body 2"].exists)
    }
}
