import XCTest

/// What only a real touch shows: UIKit's recognizers and the raw-touch
/// stream deciding between them, and SwiftUI controls laid over the canvas
/// (dimension labels, drag arrows, the Smart menu's grip). Everything a
/// gesture *does* to the model is in the app tests (`AppTests/`), which
/// drive the same code without XCUITest and run in seconds.
final class GestureUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    /// Touch + Pen: fingers navigate, so a one-finger drag with Line armed
    /// orbits instead of drawing. Finger only: the same drag draws.
    @MainActor
    func testPresetDecidesWhetherAFingerDraws() throws {
        for (preset, draws) in [("touchAndPen", false), ("fingerOnly", true)] {
            let app = XCUIApplication.launchFresh(preset: preset)
            app.useTool("sketch", in: "sketch")
            app.buttons["Top (XY)"].tap(); sleep(1) // Line is armed when a sketch opens (U4)
            app.at(c.x - 50, c.y).press(forDuration: 0.3, thenDragTo: app.at(c.x + 50, c.y + 20)); sleep(1)
            XCTAssertEqual(app.dimensionLabels.firstMatch.exists, draws,
                           "\(preset): a one-finger drag should \(draws ? "" : "not ")draw")
            app.terminate()
        }
    }

    /// Two of a rectangle's sides carry their size label right where a
    /// finger lands; a tap on a label is a tap on its side (it used to
    /// replace the selection).
    @MainActor
    func testATapOnALabelIsATapOnItsSide() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 100, c.y - 60).press(forDuration: 0.3, thenDragTo: app.at(c.x + 100, c.y + 60)); sleep(1)
        for (x, y) in [(c.x, c.y - 60), (c.x, c.y + 60), (c.x - 100, c.y), (c.x + 100, c.y)] {
            app.at(x, y).tap(); sleep(1) // the middle of each side, labels and all
        }
        XCTAssertTrue(app.staticTexts["4 lines"].exists, "all four sides selected")
        app.at(c.x + 100, c.y).tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["3 lines"].exists, "a label tap takes its side off again")
    }

    /// Dragging the push/pull arrow changes the distance live.
    @MainActor
    func testDraggingThePushPullArrow() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.centre.tap(); sleep(1)
        app.useTool("pushPull", in: "modify")
        let arrow = app.descendants(matching: .any)["pushPullArrow"]
        XCTAssertTrue(arrow.exists)
        XCTAssertFalse(arrow.frame.contains(XCUIApplication.centre), "the arrow sits off the face it drives")
        let start = arrow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -40))); sleep(2)
        let value = Double(app.buttons["pushPullArrow.value"].label) ?? 0
        XCTAssertGreaterThan(value, 0.5, "dragging up the top face's arrow pushes it out")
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

    /// Box, a circle on its top face extruded as a New Body -- the whole
    /// flow by touch -- then a tap on the extrusion's arrow without dragging
    /// goes through to the canvas (ROADMAP.md Phase 6l: it swallowed the tap).
    @MainActor
    func testSketchAndExtrudeByTouchThenTapThroughTheArrow() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.centre.tap(); sleep(1) // the box was selected whole; this picks its top face
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists, "a selected flat face is sketched on straight away")
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 45, c.y)); sleep(1)
        app.at(c.x - 15, c.y + 10).tap(); sleep(1) // inside the circle: select its region
        app.buttons["extrude.result"].tap(); sleep(1) // the result drop-down
        app.buttons["extrude.result.New Body"].tap(); sleep(1)
        app.buttons["extrude.apply"].tap(); sleep(2)
        let arrow = app.descendants(matching: .any)["extrudeArrow"]
        XCTAssertTrue(arrow.exists, "extruding selects the extrusion and shows its arrow")
        arrow.tap(); sleep(1)
        XCTAssertFalse(arrow.exists, "the tap reached the canvas and put the arrow away")
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 2"].exists, "the extrusion is a body of its own")
    }

    /// Adam: "it would be nice if I could drag around the UI boxes that pop up."
    @MainActor
    func testTheSmartMenuDragsAndComesBack() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 60, c.y)); sleep(1)
        app.at(c.x + 60, c.y).tap(); sleep(1)
        let menu = app.otherElements["smartMenu"]
        XCTAssertTrue(menu.exists)
        let before = menu.frame
        let grip = app.descendants(matching: .any)["smartMenu.grip"]
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: app.at(grip.frame.midX + 60, grip.frame.midY + 150)); sleep(1)
        XCTAssertEqual(menu.frame.midY - before.midY, 150, accuracy: 12, "it went where it was dragged")
        XCTAssertEqual(menu.frame.midX - before.midX, 60, accuracy: 12)
        app.at(c.x + 250, c.y + 60).tap(); sleep(1)
        app.at(c.x + 60, c.y).tap(); sleep(1)
        XCTAssertEqual(menu.frame.midY - before.midY, 150, accuracy: 12, "and stays there next time")
        app.descendants(matching: .any)["smartMenu.grip"].doubleTap(); sleep(1)
        XCTAssertEqual(menu.frame.midY, before.midY, accuracy: 4, "a double-tap puts it back")
    }

    /// Holding a tool explains it, and doesn't start it.
    @MainActor
    func testHoldingAToolExplainsIt() throws {
        let app = XCUIApplication.launchFresh()
        app.buttons["rail.measure"].press(forDuration: 1.0); sleep(1)
        XCTAssertTrue(app.descendants(matching: .any)["toolHelp.measure"].exists, "its help card")
        XCTAssertFalse(app.buttons["panel.done"].exists, "and Measure didn't start")
    }
}
