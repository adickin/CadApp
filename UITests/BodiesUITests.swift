import XCTest

/// ROADMAP.md Phase U6: bodies instead of staging, through the U2 Outliner.
final class BodiesUITests: XCTestCase {
    /// Body 1 then Body 2, picked in the Outliner (the new box is selected
    /// after Add, so it's dropped first) -- selection order makes Body 1 the
    /// target -- then Combine (U13; Join is its default) from the Smart menu.
    @MainActor
    private func twoBoxesUnited() -> XCUIApplication {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.addBox()
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists)
        XCTAssertTrue(app.buttons["Body 2"].exists)
        app.buttons["Body 2"].tap(); sleep(1)
        app.buttons["Body 1"].tap(); sleep(1)
        app.buttons["Body 2"].tap(); sleep(1)
        app.buttons["smart.combine"].tap(); sleep(2) // ROADMAP.md U3: from the Smart menu
        app.done()

        return app
    }

    @MainActor
    func testTwoBoxesCombineIntoOneBody() throws {
        let app = twoBoxesUnited()
        app.showSidebar("Outliner") // a tool opening put it away on iPhone (U13)
        XCTAssertTrue(app.buttons["Body 1"].exists)
        XCTAssertFalse(app.buttons["Body 2"].exists, "Body 2 is now part of Body 1")
        app.buttons["History"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Boolean union"].exists)
    }

    /// Removing the boolean gives the merged body back; hiding keeps it listed.
    @MainActor
    func testRemovingTheBooleanGivesTheBodyBack() throws {
        let app = twoBoxesUnited()
        app.showSidebar("History") // a tool opening put it away on iPhone (U13)
        // History: box, box, union -- the union is the third step.
        app.buttons.matching(identifier: "Remove step").element(boundBy: 2).tap(); sleep(2)
        app.buttons["Outliner"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Body 2"].exists, "the tool body comes back")
        app.buttons["Hide Body 2"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Show Body 2"].exists)
    }
}
