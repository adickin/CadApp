import XCTest

/// Controls that need a real tap or a real key: the numpad, the text field,
/// command search, hardware keys, the project list, units in the fields.
/// What they set in the model is checked in the app tests (`AppTests/`).
final class ControlsUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    /// A rectangle side picked by its label gives its length; round 3's
    /// numpad is digits, a point, a minus and delete -- no calculator or unit
    /// keys -- fits the phone, and sets the length.
    @MainActor
    func testTheNumpadSetsALength() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.useTool("sketch", in: "sketch")
        app.buttons["Top (XY)"].tap(); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 60, c.y - 40).press(forDuration: 0.3, thenDragTo: app.at(c.x + 60, c.y + 40)); sleep(1)
        let labels = app.dimensionLabels
        XCTAssertGreaterThanOrEqual(labels.count, 2, "a rectangle shows its two side lengths")
        labels.element(boundBy: 0).tap(); sleep(1)
        app.buttons["field.Length"].tap(); sleep(1)
        XCTAssertFalse(app.buttons["key.plus"].exists, "no calculator keys")
        XCTAssertFalse(app.buttons["key.cm"].exists, "no unit keys")
        XCTAssertTrue(app.buttons["numpad.set"].isHittable, "Set in reach")
        for key in ["7", "point", "5"] { app.buttons["key.\(key)"].tap() }
        XCTAssertEqual(app.staticTexts["numpad.display"].label, "7.5")
        app.buttons["key.back"].tap(); app.buttons["key.back"].tap()
        app.buttons["key.5"].tap()
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertEqual(app.buttons["field.Length"].value as? String, "75")
    }

    /// A new text's panel: its words are typed in the text field.
    @MainActor
    func testTypingATextsWords() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("text", in: "sketch")
        XCTAssertTrue(app.staticTexts["Tap where the text goes."].exists)
        app.centre.tap(); sleep(1)
        let field = app.textFields["text.string"]
        XCTAssertTrue(field.exists, "the new text is selected, its panel open")
        XCTAssertEqual(field.value as? String, "Text")
        field.tap(); sleep(1)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "CAD"); sleep(1)
        XCTAssertEqual(field.value as? String, "CAD")
    }

    /// Search for a tool and run it; tools the selection doesn't fit are
    /// ghosted; Return runs the best match; merged tools are found by their
    /// old names (U13).
    @MainActor
    func testCommandSearch() throws {
        let app = XCUIApplication.launchFresh()
        app.buttons["Search tools"].tap(); sleep(1)
        XCTAssertFalse(app.buttons["search.fillet"].isEnabled, "nothing to fillet yet")
        app.textFields["search.field"].typeText("cyl"); sleep(1)
        app.buttons["search.cylinder"].tap(); sleep(1)
        XCTAssertFalse(app.textFields["search.field"].exists, "search closes")
        XCTAssertTrue(app.staticTexts["Cylinder"].exists && app.buttons["panel.done"].exists, "the Cylinder tool is open")
        app.done()
        app.buttons["Search tools"].tap(); sleep(1)
        app.textFields["search.field"].typeText("chamfer"); sleep(1)
        XCTAssertTrue(app.buttons["search.fillet"].exists, "Chamfer is in Fillet")
        app.textFields["search.field"].typeText("\n"); sleep(1)
        XCTAssertTrue(app.buttons["field.Radius"].exists, "Return ran it: Fillet is open")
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

    /// Remap Box to J; J then opens Box.
    @MainActor
    func testRemapAHotkey() throws {
        // Opened by launch argument: the app menu's items time out under
        // XCUITest (see CadAppApp's -inputPreset note).
        let app = XCUIApplication()
        app.launchArguments = ["-freshDocument", "-freshSettings", "-openHotkeyEditor"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        app.buttons["hotkey.box"].tap(); sleep(1)
        app.textFields["hotkey.field"].typeText("j"); sleep(1)
        XCTAssertEqual(app.buttons["hotkey.box"].label, "Box key")
        app.buttons["Done"].tap(); sleep(1)
        app.typeKey("j", modifierFlags: []); sleep(1)
        XCTAssertTrue(app.buttons["panel.done"].exists && app.staticTexts["Box"].exists, "J is Box now")
    }

    /// Adam: "in the app a nice project list you can choose from".
    @MainActor
    func testTheProjectList() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        let projects = app.buttons["chrome.projects"]
        XCTAssertTrue(projects.exists, "the open project's name is in the top bar")
        XCTAssertTrue(projects.label.contains("Untitled"))
        app.addBox()
        projects.tap(); sleep(2)
        XCTAssertTrue(app.buttons["project.Untitled"].exists, "the project is listed")
        app.buttons["projects.new"].tap(); sleep(2)
        XCTAssertFalse(app.buttons["projects.done"].exists, "a new project opens straight away")
        XCTAssertTrue(projects.label.contains("Untitled 2"))
        projects.tap(); sleep(2)
        app.buttons["project.Untitled"].tap(); sleep(3)
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists, "the first project's box is back")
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
}
