import XCTest

/// ROADMAP.md Phase U8: handles for every number, rotate and copy.
final class HandlesUITests: XCTestCase {
    /// Types a value on the numpad that's open.
    @MainActor
    private func type(_ keys: [String], in app: XCUIApplication) {
        for key in keys { app.buttons["key.\(key)"].tap() }
        app.buttons["numpad.set"].tap(); sleep(2)
    }

    /// The Box tool shows the box before ✓, with an arrow per size; the
    /// arrow's readout sets that size, and ✓ keeps it.
    @MainActor
    func testBoxToolArrowsSizeThePreview() throws {
        let app = XCUIApplication.launchFresh()
        app.useTool("box", in: "create")
        for id in ["boxArrow.x", "boxArrow.y", "boxArrow.z"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].exists, "\(id) on the preview")
        }
        app.buttons["boxArrow.z.value"].tap(); sleep(1)
        type(["3", "5"], in: app)
        XCTAssertEqual(app.buttons["field.Height (Z)"].value as? String, "35", "the arrow and the field are one value")
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Box 40×30×35"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 1)
    }

    /// Adam: "change cylinders to define their diameter instead of radius" --
    /// the tool's field, its side arrow and the History step all say diameter.
    @MainActor
    func testCylinderIsSizedByItsDiameter() throws {
        let app = XCUIApplication.launchFresh()
        app.useTool("cylinder", in: "create")
        XCTAssertEqual(app.buttons["field.Diameter"].value as? String, "10")
        XCTAssertTrue(app.descendants(matching: .any)["cylinderArrow.diameter"].exists)
        app.buttons["cylinderArrow.diameter.value"].tap(); sleep(1)
        type(["3", "0"], in: app)
        XCTAssertEqual(app.buttons["field.Diameter"].value as? String, "30", "the arrow and the field are one value")
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Cylinder ⌀30.0 h=20.0"].exists)
        app.buttons["history.step.1"].tap(); sleep(1)
        XCTAssertEqual(app.buttons["field.Diameter"].value as? String, "30", "the step shows its diameter")
    }

    /// ✕ drops the preview: nothing is added, and there's nothing to undo.
    @MainActor
    func testCancellingTheBoxToolAddsNothing() throws {
        let app = XCUIApplication.launchFresh()
        app.useTool("box", in: "create")
        XCTAssertTrue(app.descendants(matching: .any)["boxArrow.x"].exists)
        app.buttons["panel.cancel"].tap(); sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["boxArrow.x"].exists)
        app.showSidebar("Outliner")
        XCTAssertFalse(app.buttons["Body 1"].exists)
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
    }

    /// Moving on from the Box tool without ✓ -- here, picking the preview's
    /// top face and sketching on it -- keeps the box: it used to vanish.
    @MainActor
    func testSketchingOnTheBoxPreviewKeepsTheBox() throws {
        let app = XCUIApplication.launchFresh()
        app.useTool("box", in: "create")
        app.centre.tap(); sleep(1) // the preview's top face
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "a sketch should be open on the box's top face")
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists, "the box should still be there")
        // Undo in an open sketch is the sketch's own since U13; out of it, the box is a step.
        app.buttons["Cancel Sketch"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Undo"].isEnabled, "the box is an undoable step")
    }

    /// A box step open in History has the same arrows, editing the step.
    @MainActor
    func testHistoryBoxStepHasArrows() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.showSidebar("History")
        app.buttons["history.step.1"].tap(); sleep(1)
        XCTAssertTrue(app.descendants(matching: .any)["boxArrow.x"].exists)
        app.buttons["boxArrow.x.value"].tap(); sleep(1)
        type(["5", "0"], in: app)
        XCTAssertTrue(app.staticTexts["Box 50×30×20"].exists)
    }

    /// Fillet with no edges picked: the radius glyph sits on a corner, and
    /// dragging it fillets every edge -- one step, updated by later drags.
    @MainActor
    func testFilletRadiusGlyph() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("fillet", in: "modify")
        let arrow = app.descendants(matching: .any)["filletArrow"]
        XCTAssertTrue(arrow.exists)
        app.buttons["filletArrow.value"].tap(); sleep(1)
        type(["2"], in: app)
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Fillet r=2.0"].exists)
        app.buttons["filletArrow.value"].tap(); sleep(1)
        type(["4"], in: app)
        XCTAssertTrue(app.staticTexts["Fillet r=4.0"].exists, "the same step, changed")
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 2)
    }

    /// The Plane tool's offset arrow, then ✓.
    @MainActor
    func testPlaneOffsetArrow() throws {
        let app = XCUIApplication.launchFresh()
        app.useTool("plane", in: "create")
        XCTAssertTrue(app.descendants(matching: .any)["planeArrow"].exists)
        app.buttons["planeArrow.value"].tap(); sleep(1)
        type(["2", "5"], in: app)
        XCTAssertEqual(app.buttons["field.Offset"].value as? String, "25")
        app.done()
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["plane.Plane 1"].exists)
    }

    /// Typing an angle turns the body about its middle: rings with knobs
    /// on the gizmo, and the Move step reads as a turn.
    @MainActor
    func testRotateByTypedAngle() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox() // selected; since U13 nothing starts by itself
        XCTAssertFalse(app.descendants(matching: .any)["rotateKnob.z"].exists, "no gizmo until Move is picked")
        app.useTool("move", in: "arrange")
        for id in ["rotateKnob.x", "rotateKnob.y", "rotateKnob.z"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].exists, "\(id) on the gizmo")
        }
        app.buttons["Rotate"].tap(); sleep(1) // folded until there's a turn (U13)
        app.buttons["field.Rotate Z"].tap(); sleep(1)
        type(["4", "5"], in: app)
        XCTAssertEqual(app.buttons["field.Rotate Z"].value as? String, "45")
        XCTAssertEqual(app.buttons["field.X"].value as? String, "0", "turned about its own middle, which stays put")
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Move and turn"].exists)
    }

    /// Dragging a ring's knob turns the body in 15 degree steps.
    @MainActor
    func testDraggingARingKnob() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("move", in: "arrange")
        let knob = app.descendants(matching: .any)["rotateKnob.z"]
        XCTAssertTrue(knob.exists)
        let start = knob.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 60)), withVelocity: .fast,
                    thenHoldForDuration: 0.1); sleep(2)
        let angle = Double(app.buttons["field.Rotate Z"].value as? String ?? "0") ?? 0
        XCTAssertNotEqual(angle, 0, "the knob turned the body")
        XCTAssertEqual(angle.truncatingRemainder(dividingBy: 15), 0, accuracy: 1e-9, "in 15 degree steps")
    }

    /// ✕ backs out of everything the tool did (U13): a typed move, undone,
    /// with the box back where it was and a single step in History.
    @MainActor
    func testCancelUndoesTheToolsWork() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("move", in: "arrange")
        app.buttons["field.X"].tap(); sleep(1)
        type(["2", "5"], in: app)
        app.buttons["panel.cancel"].tap(); sleep(2)
        XCTAssertFalse(app.buttons["panel.done"].exists, "the tool closed")
        app.showSidebar("History")
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 1, "only the box: the move is gone")
    }

    /// Copy mode: the move makes Body 2 and moves it; Body 1 stays.
    @MainActor
    func testCopyMode() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("move", in: "arrange")
        app.buttons["Copy"].tap(); sleep(1)
        app.buttons["field.X"].tap(); sleep(1)
        type(["6", "0"], in: app)
        XCTAssertTrue(app.staticTexts["A copy of Body 1."].exists)
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists)
        XCTAssertTrue(app.buttons["Body 2"].exists)
        XCTAssertTrue(app.buttons["Body 2"].isSelected, "the copy is what's selected and moving")
        // A second move in the session moves the same copy.
        app.buttons["field.Y"].tap(); sleep(1)
        type(["1", "0"], in: app)
        XCTAssertFalse(app.buttons["Body 3"].exists)
    }
}
