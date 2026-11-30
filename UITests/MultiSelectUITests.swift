import XCTest

/// Adam: "right now I can only select one edge at a time. I'd like to select
/// multiple things at the same time, so I could select multiple edges and
/// then fillet them."
final class MultiSelectUITests: XCTestCase {
    /// Spots that each pick an edge of the box, found by tapping down from
    /// the middle at a few places across (the view's edges aren't at fixed
    /// pixels), clearing between taps.
    @MainActor
    private func edgeSpots(_ app: XCUIApplication, count: Int) -> [CGPoint] {
        let c = XCUIApplication.centre
        var spots: [CGPoint] = []
        for dx in [CGFloat(-70), 70, 0, -35, 35] where spots.count < count {
            for dy in stride(from: CGFloat(-90), through: 110, by: 4) {
                app.at(c.x + dx, c.y + dy).tap(); sleep(1)
                let hit = app.staticTexts["Edge of Body 1"].exists
                app.at(700, 330).tap(); sleep(1)
                if hit { spots.append(CGPoint(x: c.x + dx, y: c.y + dy)); break }
            }
        }
        return spots
    }

    @MainActor
    func testTapSeveralEdgesThenFilletThemInOneStep() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        let spots = edgeSpots(app, count: 3)
        XCTAssertGreaterThanOrEqual(spots.count, 2, "found edges to tap: \(spots)")
        for spot in spots { app.at(spot.x, spot.y).tap(); sleep(1) }
        let label = "\(spots.count) edges"
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch.exists,
                      "every tapped edge is in the selection (\(label))")
        // A tap on one of them takes just that one out.
        app.at(spots[0].x, spots[0].y).tap(); sleep(1)
        let fewer = spots.count - 1 == 1 ? "Edge of Body 1" : "\(spots.count - 1) edges"
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fewer)).firstMatch.exists, "down to \(fewer)")
        app.at(spots[0].x, spots[0].y).tap(); sleep(1)
        XCTAssertTrue(app.buttons["smart.fillet"].exists, "several edges offer Fillet")
        app.buttons["smart.fillet"].tap(); sleep(2)
        app.done()
        app.showSidebar("History")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.step.'")).count, 2,
                       "the box and one fillet step for all the edges")
        XCTAssertTrue(app.buttons["history.step.2"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'failed' OR label CONTAINS 'error'")).firstMatch.exists)
    }

    /// Faces add up too, and a tap on empty space clears everything.
    @MainActor
    func testAnEmptyTapClears() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        let spots = edgeSpots(app, count: 1)
        app.centre.tap(); sleep(1)
        if let edge = spots.first { app.at(edge.x, edge.y).tap(); sleep(1) }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 face' AND label CONTAINS '1 edge'")).firstMatch.exists,
                      "a face and an edge, together")
        app.at(700, 330).tap(); sleep(1)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'face' OR label CONTAINS 'edge'")).firstMatch.exists)
    }

    // The default box's top edges, from a screenshot of the Home view: a
    // diamond, the two back edges its outline against the background.
    private let backLeft = CGPoint(x: 356, y: 116), backRight = CGPoint(x: 508, y: 127)
    private let frontLeft = CGPoint(x: 379, y: 196), frontRight = CGPoint(x: 531, y: 207)

    /// Adam: "say I wanted to pick all top 4 edges -- I cannot." An edge was
    /// named by its end corner (shared by three edges), so a second edge ending
    /// there took the first out.
    @MainActor
    func testAllFourTopEdgesOfABox() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        for edge in [backLeft, backRight, frontLeft, frontRight] { app.at(edge.x, edge.y).tap(); sleep(1) }
        XCTAssertTrue(app.staticTexts["4 edges"].exists, "all four top edges selected")
        app.at(frontRight.x, frontRight.y).tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["3 edges"].exists, "a tap on one takes just that one out")
        app.at(frontRight.x, frontRight.y).tap(); sleep(1)
        app.buttons["smart.fillet"].tap(); sleep(2)
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.buttons["history.step.2"].exists, "one fillet step")
        XCTAssertFalse(app.buttons["history.step.3"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'failed' OR label CONTAINS 'error'")).firstMatch.exists)
    }

    /// Quick taps, the back two a hair off the model (beyond its outline):
    /// neither clears the selection, nor do two quick taps on two edges count
    /// as a double-tap (which framed the body, or picked it with the Pencil).
    @MainActor
    func testQuickTapsJustOffTheOutlineStillAddEdges() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.at(700, 330).tap(); sleep(1)
        app.at(backLeft.x - 2, backLeft.y - 5).tap()
        app.at(backRight.x + 2, backRight.y - 5).tap()
        app.at(frontLeft.x, frontLeft.y).tap()
        app.at(frontRight.x, frontRight.y).tap(); sleep(2)
        XCTAssertTrue(app.staticTexts["4 edges"].exists, "all four, the outline ones picked from just outside")
    }
}
