import XCTest

/// ROADMAP.md Phase U9: more sketch tools. Each test sketches on the ground
/// grid, looking straight down, so screen directions are the plane's.
final class SketchToolsUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201) // XCUIApplication.centre

    @MainActor
    private func sketchOnGrid() -> XCUIApplication {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
        return app
    }

    @MainActor
    private func drag(_ app: XCUIApplication, _ a: CGPoint, _ b: CGPoint) {
        app.at(a.x, a.y).press(forDuration: 0.3, thenDragTo: app.at(b.x, b.y)); sleep(1)
    }

    /// Three-point arc: a stroke for the ends, then a touch for the bulge.
    @MainActor
    func testThreePointArc() throws {
        let app = sketchOnGrid()
        app.useTool("arc", in: "sketch")
        drag(app, CGPoint(x: c.x - 60, y: c.y), CGPoint(x: c.x + 60, y: c.y))
        XCTAssertTrue(app.staticTexts["Now touch the arc's third point."].exists)
        XCTAssertFalse(app.dimensionLabels.firstMatch.exists, "nothing committed yet")
        app.at(c.x, c.y - 60).tap(); sleep(1)
        let radius = app.buttons.matching(NSPredicate(format: "label MATCHES 'R[0-9.]+'")).firstMatch
        XCTAssertTrue(radius.exists, "the arc carries a radius label")
        XCTAssertFalse(app.staticTexts["Now touch the arc's third point."].exists)
    }

    /// A polygon is a closed region straight away.
    @MainActor
    func testPolygonMakesARegion() throws {
        let app = sketchOnGrid()
        app.useTool("polygon", in: "sketch")
        drag(app, CGPoint(x: c.x, y: c.y), CGPoint(x: c.x + 70, y: c.y))
        app.at(c.x + 35, c.y - 20).tap(); sleep(1) // between two construction spokes
        XCTAssertTrue(app.descendants(matching: .any)["regionArrow"].exists, "the hexagon is one region")
    }

    /// The Point tool places a point (selected, so Delete would remove it).
    @MainActor
    func testPointTool() throws {
        let app = sketchOnGrid()
        app.useTool("point", in: "sketch")
        app.at(c.x + 30, c.y + 30).tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["1 point"].exists)
    }

    /// Trim: a horizontal line crossed by a vertical one; trimming its left
    /// end leaves the right part only.
    @MainActor
    func testTrimAnEnd() throws {
        let app = sketchOnGrid()
        drag(app, CGPoint(x: c.x - 120, y: c.y + 40), CGPoint(x: c.x + 120, y: c.y + 40))
        app.useTool("line", in: "sketch")
        drag(app, CGPoint(x: c.x, y: c.y - 40), CGPoint(x: c.x, y: c.y + 120))
        let before = app.dimensionLabels.allElementsBoundByIndex.compactMap { Double($0.label) }.max() ?? 0
        app.useTool("trim", in: "sketch")
        app.at(c.x - 90, c.y + 40).tap(); sleep(1)
        let after = app.dimensionLabels.allElementsBoundByIndex.compactMap { Double($0.label) }
        XCTAssertEqual(after.count, 2, "still two lines")
        XCTAssertLessThan(after.max() ?? 0, before, "the long line got shorter")
    }

    /// Offset a circle from the Smart menu: a second, bigger circle.
    @MainActor
    func testOffsetACircle() throws {
        let app = sketchOnGrid()
        app.useTool("circle", in: "sketch")
        drag(app, CGPoint(x: c.x, y: c.y), CGPoint(x: c.x + 60, y: c.y))
        app.at(c.x, c.y - 60).tap(); sleep(1) // on the circle
        XCTAssertTrue(app.staticTexts["1 circle"].exists)
        app.buttons["smart.offset"].tap(); sleep(1)
        let radii = app.buttons.matching(NSPredicate(format: "label MATCHES 'R[0-9.]+'"))
        XCTAssertEqual(radii.count, 2)
        XCTAssertTrue(app.buttons["field.Offset"].exists, "the offset's distance can still change")
    }

    /// Constraints page: a horizontal line's constraint is listed, can be
    /// turned off, and deleted.
    @MainActor
    func testConstraintsPanel() throws {
        let app = sketchOnGrid()
        drag(app, CGPoint(x: c.x - 80, y: c.y + 40), CGPoint(x: c.x + 80, y: c.y + 40))
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons["constraint.Horizontal"].exists)
        app.buttons["Turn off Horizontal"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Turn on Horizontal"].exists)
        app.buttons["Delete Horizontal"].tap(); sleep(1)
        XCTAssertFalse(app.buttons["constraint.Horizontal"].exists)
    }

    /// Project a box's edges into a sketch on its top face: fixed
    /// construction geometry.
    @MainActor
    func testProjectEdges() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        app.centre.doubleTap(); sleep(2) // look straight at the top face
        app.centre.tap(); sleep(1)
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
        app.useTool("project", in: "sketch")
        app.showSidebar("Constraints")
        XCTAssertTrue(app.buttons.matching(identifier: "constraint.Fixed").count >= 4, "projected corners are fixed")
    }
}
