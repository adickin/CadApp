import XCTest

/// ROADMAP.md Phase U12: Replace Face, Extend, box select adding and picking
/// faces, section only, a pattern about a picked axis, nested folders,
/// remapped hotkeys, the pivot knob.
final class U12UITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    @MainActor
    private func type(_ keys: [String], in app: XCUIApplication) {
        for key in keys { app.buttons["key.\(key)"].tap() }
        app.buttons["numpad.set"].tap(); sleep(2)
    }

    /// A plane 30 above the ground (the box is 20 tall), nothing else selected.
    @MainActor
    private func addPlaneAbove(_ app: XCUIApplication) {
        app.useTool("plane", in: "create")
        app.buttons["field.Offset"].tap(); sleep(1)
        type(["3", "0"], in: app)
        app.done()
    }

    /// The box's top face moved up onto a plane: one Replace Face step, no error.
    @MainActor
    func testReplaceFaceOntoAPlane() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        addPlaneAbove(app)
        // A tap replaces the selection since U13: Select Multiple adds the
        // top face to the plane.
        app.buttons["chrome.multiSelect"].tap(); sleep(1)
        app.centre.tap(); sleep(1)
        XCTAssertTrue(app.buttons["smart.replaceFace"].exists, "a face and a plane suggest Replace Face")
        app.buttons["smart.replaceFace"].tap(); sleep(1)
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Replace face"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'square to the face' OR label CONTAINS 'doesn'")).firstMatch.exists)
    }

    /// Extend: a short line grows to the vertical one it points at.
    @MainActor
    func testExtendALine() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.at(c.x - 140, c.y + 40).press(forDuration: 0.3, thenDragTo: app.at(c.x - 60, c.y + 40)); sleep(1)
        app.useTool("line", in: "sketch")
        app.at(c.x, c.y - 40).press(forDuration: 0.3, thenDragTo: app.at(c.x, c.y + 120)); sleep(1)
        let before = app.dimensionLabels.allElementsBoundByIndex.compactMap { Double($0.label) }.reduce(0, +)
        app.useTool("extend", in: "sketch")
        app.at(c.x - 66, c.y + 40).tap(); sleep(1)
        let after = app.dimensionLabels.allElementsBoundByIndex.compactMap { Double($0.label) }
        XCTAssertEqual(after.count, 2)
        XCTAssertGreaterThan(after.reduce(0, +), before + 1, "the short line got longer")
    }

    /// A box drag over empty canvas keeps what was selected (it adds now).
    @MainActor
    func testBoxSelectAdds() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        XCTAssertTrue(app.staticTexts["Body 1"].exists)
        app.at(160, 300).press(forDuration: 0.8, thenDragTo: app.at(240, 380)); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "an empty box adds nothing and clears nothing")
    }

    /// With bodies (and edges) filtered out, a box picks faces.
    @MainActor
    func testBoxSelectPicksFaces() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        app.buttons["Selection filter"].tap(); sleep(1)
        app.buttons["filter.bodies"].tap()
        app.buttons["filter.edges"].tap(); sleep(1)
        app.at(600, 60).tap(); sleep(1)
        app.at(150, 75).press(forDuration: 0.8, thenDragTo: app.at(860, 395)) // below the top bar (the project name); sleep(1)
        XCTAssertTrue(app.buttons["smart.shell"].exists, "faces are selected: Shell is offered")
    }

    /// Section only: a toggle on the section controls.
    @MainActor
    func testSectionOnly() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.buttons["Section"].tap(); sleep(2)
        app.buttons["Section only"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Show bodies"].exists)
        app.buttons["Show bodies"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Section only"].exists)
    }

    /// A circular pattern about a plane's normal, picked from the Outliner.
    @MainActor
    func testCircularPatternAboutAPickedPlane() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        addPlaneAbove(app)
        app.showSidebar("Outliner")
        app.buttons["plane.Plane 1"].tap(); sleep(1) // deselect it
        app.buttons["Body 1"].tap(); sleep(1)
        app.useTool("pattern", in: "modify")
        app.buttons["Circular"].tap(); sleep(1)
        app.showSidebar("Outliner") // the tool put it away on iPhone (U13)
        app.buttons["plane.Plane 1"].tap(); sleep(3)
        XCTAssertTrue(app.buttons["Picked"].exists, "the plane is the axis")
        XCTAssertFalse(app.staticTexts["pattern.axisHint"].exists, "no hint once an axis is picked")
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Circular pattern 3 over 360.0\u{00B0}"].exists)
    }

    /// A folder inside a folder, a body moved into it.
    @MainActor
    func testNestedFolders() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.showSidebar("Outliner")
        app.buttons["outliner.newFolder"].tap(); sleep(1)
        app.buttons["Folder 1 options"].tap(); sleep(1)
        app.buttons["New Folder Inside"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["folder.Folder 2"].exists)
        app.buttons["Body 1 options"].tap(); sleep(1)
        app.buttons["Move to Folder"].tap(); sleep(1)
        app.buttons["Folder 1 / Folder 2"].tap(); sleep(1)
        app.buttons["Hide Folder 1"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Show Folder 1"].exists)
        XCTAssertTrue(app.buttons["Hide Folder 2"].exists, "the inner folder's own eye is still open")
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

    /// The Move pivot is a knob that drags without moving the body.
    @MainActor
    func testPivotKnobDrags() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("move", in: "arrange")
        let knob = app.descendants(matching: .any)["move.pivotKnob"]
        XCTAssertTrue(knob.waitForExistence(timeout: 3), "Move shows its pivot knob")
        let start = knob.frame
        knob.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: app.at(start.midX + 60, start.midY - 30)); sleep(1)
        XCTAssertNotEqual(knob.frame.midX, start.midX, accuracy: 5, "the pivot moved")
    }
}
