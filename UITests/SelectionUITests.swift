import XCTest

/// ROADMAP.md Phase U1: one selection, selection-based dimensions, and the
/// intent layer's input presets. The selection bar (U2) names the selection.
final class SelectionUITests: XCTestCase {
    /// U13: a tap replaces the selection (tapping what's selected keeps it);
    /// Select Multiple makes taps add and take away; an empty tap clears;
    /// Select Body selects upward. Selecting never starts a tool.
    @MainActor
    func testTapReplacesAndSelectMultipleToggles() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "a new body is selected")
        XCTAssertTrue(app.buttons["smart.move"].exists, "the Smart menu offers its tools")
        XCTAssertFalse(app.buttons["panel.done"].exists, "and nothing has started by itself")
        app.at(700, 330).tap(); sleep(1) // empty canvas, lower right of the model
        XCTAssertFalse(app.staticTexts["Body 1"].exists)
        app.centre.tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Face of Body 1"].exists)
        XCTAssertFalse(app.buttons["panel.done"].exists, "a face doesn't start Push/Pull either")
        app.centre.tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Face of Body 1"].exists, "tapping the selected face keeps it")
        app.buttons["chrome.multiSelect"].tap(); sleep(1)
        app.centre.tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Face of Body 1"].exists, "with Select Multiple, a tap takes it out")
        app.buttons["chrome.multiSelect"].tap(); sleep(1)
        app.centre.tap(); sleep(1)
        app.buttons["smart.selectBody"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Body 1"].exists, "Select Body selects the whole body")
    }

    /// U13 (Adam, on the phone: "it's hard to select an edge"): a tap within
    /// a fingertip of an edge picks the edge. Tapping down from the top face's
    /// middle, the taps that pick an edge must span at least 10 pt -- an edge
    /// is ~2 px, so only the tolerance makes a band that wide.
    @MainActor
    func testATapNearAnEdgePicksTheEdge() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        let c = XCUIApplication.centre
        var edgeHits: [CGFloat] = []
        for dy in stride(from: CGFloat(0), through: 80, by: 3) {
            app.at(c.x, c.y + dy).tap(); sleep(1)
            if app.staticTexts["Edge of Body 1"].exists { edgeHits.append(dy) }
            app.at(700, 330).tap(); sleep(1)
        }
        XCTAssertFalse(edgeHits.isEmpty, "some tap picked an edge")
        // The longest unbroken run of edge picks (3 pt apart): 4 in a row is
        // a band at least 9 pt wide around one edge, not two exact hits.
        var longest = 0, run = 0, previous: CGFloat?
        for dy in edgeHits {
            run = previous.map { dy - $0 == 3 } == true ? run + 1 : 1
            longest = max(longest, run)
            previous = dy
        }
        XCTAssertGreaterThanOrEqual(longest, 4, "a band, not a pixel: \(edgeHits)")
    }

    /// U13: a finger double-tap on a face only looks at it -- no sketch opens,
    /// and the face is still selected (its two taps don't cancel out).
    @MainActor
    func testDoubleTapOnlyLooks() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        app.centre.doubleTap(); sleep(2)
        XCTAssertFalse(app.buttons["Finish Sketch"].exists, "no sketch")
        XCTAssertTrue(app.staticTexts["Face of Body 1"].exists)
    }

    /// No Dimension mode: a rectangle edge, picked by its label, gives its
    /// length and suggests constraints; an empty tap clears it.
    @MainActor
    func testDimensionFollowsTheSelection() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        let c = XCUIApplication.centre
        app.useTool("sketch", in: "sketch")
        app.buttons["Top (XY)"].tap(); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 60, c.y - 40).press(forDuration: 0.3, thenDragTo: app.at(c.x + 60, c.y + 40)); sleep(1)
        XCTAssertFalse(app.buttons["field.Length"].exists)

        let labels = app.dimensionLabels
        XCTAssertGreaterThanOrEqual(labels.count, 2, "a rectangle shows its two side lengths")
        labels.element(boundBy: 0).tap(); sleep(1)
        XCTAssertTrue(app.buttons["field.Length"].exists, "a selected line shows its length")
        XCTAssertTrue(app.buttons["smart.horizontal"].exists, "and the Smart menu suggests constraints for it")

        // Round 3: the numpad is digits, a point, a minus and delete -- no
        // calculator or unit keys (units are a setting) -- and fits the phone.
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

        app.at(700, 330).tap(); sleep(1) // empty canvas clears the sketch selection
        XCTAssertFalse(app.buttons["field.Length"].exists)
        XCTAssertFalse(app.buttons["smart.horizontal"].exists)
    }

    /// Touch + Pen: fingers navigate, so a one-finger drag with Line armed
    /// orbits instead of drawing. Finger only: the same drag draws.
    @MainActor
    func testPresetDecidesWhetherAFingerDraws() throws {
        for (preset, draws) in [("touchAndPen", false), ("fingerOnly", true)] {
            let app = XCUIApplication.launchFresh(preset: preset)
            let c = XCUIApplication.centre
            app.useTool("sketch", in: "sketch")
            app.buttons["Top (XY)"].tap(); sleep(1) // Line is armed when a sketch opens (U4)
            app.at(c.x - 50, c.y).press(forDuration: 0.3, thenDragTo: app.at(c.x + 50, c.y + 20)); sleep(1)
            XCTAssertEqual(app.dimensionLabels.firstMatch.exists, draws,
                           "\(preset): a one-finger drag should \(draws ? "" : "not ")draw")
            app.terminate()
        }
    }
}
