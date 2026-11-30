import XCTest

/// Adam: "when I make a rectangle, then try to select the edges, I cannot
/// select all the edges. Also it needs an auto centre thing so it's easy to
/// centre things. And for the text, drawing a box around it -- then I can
/// select which line I want to set a constraint on: the left letter 3 mm
/// from the left side of a box."
final class SketchBoxAndCentreUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    /// Two of a rectangle's sides carry their size label right where a finger
    /// lands; a tap on the label used to replace the selection.
    @MainActor
    func testEveryEdgeOfARectangleSelects() throws {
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

    /// A text's box: a tap just outside the letters picks its side, and that
    /// side dimensions to a line -- the text moves with it.
    @MainActor
    func testTheTextsBoxSideDimensionsToALine() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.at(c.x - 150, c.y - 80).press(forDuration: 0.3, thenDragTo: app.at(c.x - 150, c.y + 80)); sleep(1)
        app.useTool("text", in: "sketch")
        app.at(c.x, c.y + 40).tap(); sleep(1)        // its box: about x 405...471, y 218...243
        app.at(c.x + 250, c.y + 60).tap(); sleep(1)  // clear the selection
        app.at(c.x - 39, c.y + 30).tap(); sleep(1)   // just left of the letters
        XCTAssertTrue(app.staticTexts["1 line"].exists, "the box's left side")
        app.at(c.x - 150, c.y + 30).tap(); sleep(1)  // and the line
        XCTAssertTrue(app.staticTexts["2 lines"].exists)
        let field = app.buttons["field.Distance"]
        XCTAssertTrue(field.exists, "two parallel lines give a distance")
        field.tap(); sleep(1)
        app.buttons["key.3"].tap()
        app.buttons["numpad.set"].tap(); sleep(2)
        XCTAssertEqual(app.buttons["field.Distance"].value as? String, "3")
        app.at(c.x + 250, c.y + 60).tap(); sleep(1)
        app.at(c.x, c.y + 30).tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["1 text"].exists, "the text has gone from where it was")
        app.at(c.x - 150 + 18 + 33, c.y + 30).tap(); sleep(1) // 3 mm (about 18 pt) in from the line
        XCTAssertTrue(app.staticTexts["1 text"].exists, "it sits 3 mm from the line")
        app.showSidebar("Constraints")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'constraint.'")).count, 2,
                       "the line's vertical and the 3 mm -- the box's own aren't listed")
    }

    /// Dragged out round a circle's centre, a rectangle snaps centred on it.
    @MainActor
    func testARectangleAutoCentresOnACircle() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 130, c.y)); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 60, c.y - 40).press(forDuration: 0.3, thenDragTo: app.at(c.x + 66, c.y + 45)); sleep(1)
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons["constraint.Centred"].exists, "held centred on the circle")
    }

    /// Inside another rectangle -- a face's outline -- it centres on that.
    @MainActor
    func testARectangleAutoCentresInAnotherRectangle() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 160, c.y - 100).press(forDuration: 0.3, thenDragTo: app.at(c.x + 160, c.y + 100)); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 50, c.y - 30).press(forDuration: 0.3, thenDragTo: app.at(c.x + 56, c.y + 35)); sleep(1)
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons["constraint.Centred"].exists, "held centred in the big one")
    }

    /// Off to one side, nothing to centre on: a plain rectangle.
    @MainActor
    func testARectangleAwayFromAnyCentreIsPlain() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("circle", in: "sketch")
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + 50, c.y)); sleep(1)
        app.useTool("rectangle", in: "sketch")
        app.at(c.x + 80, c.y - 40).press(forDuration: 0.3, thenDragTo: app.at(c.x + 200, c.y + 40)); sleep(1)
        app.showSidebar("Constraints")
        XCTAssertFalse(app.buttons["constraint.Centred"].exists)
    }

    /// Along a small rectangle's sides, near the corners too: each tap picks
    /// a side -- not its corner, and not the side whose label is close by
    /// (Adam: "some edges, when selected, select a different edge").
    @MainActor
    func testTapsAlongASmallRectanglePickItsSides() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 50, c.y - 25).press(forDuration: 0.3, thenDragTo: app.at(c.x + 50, c.y + 25)); sleep(1)
        var lengths: [String: [String]] = ["across": [], "up": []]
        let taps: [(String, CGFloat, CGFloat)] = [
            ("across", c.x - 38, c.y - 25), ("across", c.x + 38, c.y - 25), ("across", c.x - 38, c.y + 25), ("across", c.x + 38, c.y + 25),
            ("up", c.x - 50, c.y - 13), ("up", c.x - 50, c.y + 13), ("up", c.x + 50, c.y - 13), ("up", c.x + 50, c.y + 13),
        ]
        for (kind, x, y) in taps {
            app.at(c.x + 250, c.y + 60).tap(); sleep(1)
            app.at(x, y).tap(); sleep(1)
            XCTAssertTrue(app.staticTexts["1 line"].exists, "a side at (\(x - c.x), \(y - c.y)), not a corner")
            lengths[kind]?.append(app.buttons["field.Length"].value as? String ?? "?")
        }
        XCTAssertEqual(Set(lengths["across"]!).count, 1, "the top and bottom taps all picked a side across: \(lengths)")
        XCTAssertEqual(Set(lengths["up"]!).count, 1, "the side taps all picked an upright side: \(lengths)")
        XCTAssertNotEqual(lengths["across"]!.first, lengths["up"]!.first)
    }

    /// The box's bottom and sides pick on the dashes; the letters' middle is the text.
    @MainActor
    func testEverySideOfTheTextsBoxPicks() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("text", in: "sketch")
        app.at(c.x, c.y + 40).tap(); sleep(1)        // its box: about x 405...471, y 218...243
        for (x, y) in [(c.x, c.y + 42), (c.x - 32, c.y + 30), (c.x + 33, c.y + 30), (c.x + 10, c.y + 17)] {
            app.at(c.x + 250, c.y + 60).tap(); sleep(1)
            app.at(x, y).tap(); sleep(1)
            XCTAssertTrue(app.staticTexts["1 line"].exists, "the box's side at (\(x - c.x), \(y - c.y))")
        }
        app.at(c.x + 250, c.y + 60).tap(); sleep(1)
        app.at(c.x, c.y + 30).tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["1 text"].exists, "the letters' middle is the text")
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
}
