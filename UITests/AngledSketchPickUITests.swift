import XCTest

/// Adam: "drop a rectangle onto a plane, then try to select the top edge
/// along the x axis -- it selects a different edge. Same with any edges on
/// the bottom." Seen at an angle, picking measured in the plane's own
/// millimetres with one scale for the whole view, so foreshortened sides
/// measured wrong; and glyphs, spaced in millimetres, sat on the lines.
final class AngledSketchPickUITests: XCTestCase {
    private let c = CGPoint(x: 437, y: 201)

    @MainActor
    func testEverySideOfARectangleSeenAtAnAnglePicks() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        app.sketchOnGrid()
        app.useTool("rectangle", in: "sketch")
        app.at(c.x - 100, c.y - 60).press(forDuration: 0.3, thenDragTo: app.at(c.x + 100, c.y + 60)); sleep(1)
        app.buttons["Home"].tap(); sleep(2)
        // The corners on screen in the Home view (measured off a screenshot):
        // a diamond, the long sides running down-right, the short down-left.
        let top = CGPoint(x: 413, y: 147), left = CGPoint(x: 330, y: 185)
        let right = CGPoint(x: 558, y: 216), bottom = CGPoint(x: 473, y: 282)
        let sides: [(name: String, a: CGPoint, b: CGPoint, long: Bool)] = [
            ("far short side", left, top, false), ("far long side", top, right, true),
            ("near long side", left, bottom, true), ("near short side", bottom, right, false),
        ]
        var misses: [String] = []
        for side in sides {
            for t in [0.25, 0.5, 0.75] as [CGFloat] {
                let p = CGPoint(x: side.a.x + (side.b.x - side.a.x) * t, y: side.a.y + (side.b.y - side.a.y) * t)
                app.at(700, 330).tap(); sleep(1)
                app.at(p.x, p.y).tap(); sleep(1)
                let field = app.buttons["field.Length"]
                let length = field.exists ? Double(field.value as? String ?? "") : nil
                let picked = app.staticTexts["1 line"].exists && length.map { ($0 > 27) == side.long } == true
                if !picked { misses.append("\(side.name) at \(Int(t * 100))%: \(length.map { "\($0)" } ?? "no line")") }
            }
        }
        XCTAssertTrue(misses.isEmpty, "taps that didn't pick their side: \(misses)")
    }
}
