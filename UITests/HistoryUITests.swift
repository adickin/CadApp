import XCTest

/// ROADMAP.md Phase U7: the History sidebar edits the model.
final class HistoryUITests: XCTestCase {
    /// Tapping a step opens its settings; changing one rebuilds the step and
    /// everything after it.
    @MainActor
    func testEditingAnEarlierStep() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.centre.tap(); sleep(1) // the top face
        app.useTool("pushPull", in: "modify")
        app.buttons["pushPullArrow.value"].tap(); sleep(1)
        app.buttons["key.5"].tap()
        app.buttons["numpad.set"].tap(); sleep(2)

        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Push face 5.0"].exists)
        app.buttons["history.step.1"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Step 1: Box 40×30×20"].exists, "the box's settings open")
        app.buttons["field.Height (Z)"].tap(); sleep(1)
        for key in ["3", "5"] { app.buttons["key.\(key)"].tap() }
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertTrue(app.staticTexts["Box 40×30×35"].exists, "the step changed in place")
        XCTAssertTrue(app.staticTexts["Push face 5.0"].exists, "and the later step is still there, rebuilt on it")
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 2)
    }

    /// ⚠ prototype: with the filter on, steps that don't build the selected
    /// body fold into "Other steps".
    @MainActor
    func testRelevanceFilter() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.addBox() // Body 2, selected
        app.showSidebar("History")
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 2)
        app.switches["Only the selection's steps"].tap(); sleep(1)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 1, "only Body 2's step shows")
        XCTAssertTrue(app.staticTexts["Other steps (1)"].exists)
    }
}
