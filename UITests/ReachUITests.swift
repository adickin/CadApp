import XCTest

/// ROADMAP.md Phase U10: command search, hotkeys, selection filters, box select.
final class ReachUITests: XCTestCase {
    /// Search for a tool and run it; tools the selection doesn't fit are ghosted.
    @MainActor
    func testCommandSearchRunsATool() throws {
        let app = XCUIApplication.launchFresh()
        app.buttons["Search tools"].tap(); sleep(1)
        XCTAssertTrue(app.textFields["search.field"].exists)
        XCTAssertFalse(app.buttons["search.fillet"].isEnabled, "nothing to fillet yet")
        app.textFields["search.field"].typeText("cyl"); sleep(1)
        app.buttons["search.cylinder"].tap(); sleep(1)
        XCTAssertFalse(app.textFields["search.field"].exists, "search closes")
        XCTAssertTrue(app.staticTexts["Cylinder"].exists && app.buttons["panel.done"].exists, "the Cylinder tool is open")
    }

    /// Return runs the best match.
    @MainActor
    func testSearchReturnRunsTheFirstMatch() throws {
        let app = XCUIApplication.launchFresh()
        app.buttons["Search tools"].tap(); sleep(1)
        app.textFields["search.field"].typeText("box\n"); sleep(1)
        XCTAssertTrue(app.staticTexts["Box"].exists && app.buttons["panel.done"].exists)
    }

    /// Hardware keys: B opens Box, B again puts it down, X opens search.
    /// (Esc and Cmd-K aren't asserted: the simulator's synthesized Esc never
    /// reached the app, and Cmd-K only sometimes -- ROADMAP.md U10.)
    @MainActor
    func testHotkeys() throws {
        let app = XCUIApplication.launchFresh()
        app.typeKey("b", modifierFlags: []); sleep(1)
        XCTAssertTrue(app.buttons["panel.done"].exists, "B is Box")
        app.typeKey("b", modifierFlags: []); sleep(1)
        XCTAssertFalse(app.buttons["panel.done"].exists, "its key again puts it down")
        app.typeKey("x", modifierFlags: []); sleep(1)
        XCTAssertTrue(app.textFields["search.field"].exists, "X opens search")
    }

    /// U13: the merged tools are found by their old names.
    @MainActor
    func testSearchFindsMergedToolsByOldNames() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.buttons["Search tools"].tap(); sleep(1)
        app.textFields["search.field"].typeText("chamfer"); sleep(1)
        XCTAssertTrue(app.buttons["search.fillet"].exists, "Chamfer is in Fillet")
        app.textFields["search.field"].typeText("\n"); sleep(1)
        XCTAssertTrue(app.buttons["field.Radius"].exists, "Fillet is open")
    }

    /// Bodies only: tapping a face picks its body.
    @MainActor
    func testSelectionFilterBodiesOnly() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        app.buttons["Selection filter"].tap(); sleep(1)
        app.buttons["filter.faces"].tap()
        app.buttons["filter.edges"].tap(); sleep(1)
        XCTAssertEqual(app.buttons["filter.faces"].value as? String, "off")
        app.at(600, 60).tap(); sleep(1) // dismiss the popover (it sits bottom right)
        app.centre.tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "the face's body, not the face")
    }

    /// Finger box select: hold, then drag round the box -- it's selected.
    @MainActor
    func testBoxSelectAroundABody() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Body 1"].exists)
        app.at(150, 75).press(forDuration: 0.8, thenDragTo: app.at(860, 395)) // below the top bar (the project name); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "the box inside the rectangle is selected")
    }
}
