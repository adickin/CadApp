import XCTest

/// ROADMAP.md Phase 6l: "if I draw a small circle the UI radius overlaps the
/// entire thing".
final class DimensionLabelTests: XCTestCase {
    @MainActor
    func testSmallCircleRadiusLabelSitsOutsideTheCircle() throws {
        let app = XCUIApplication.launchFresh()
        let c = XCUIApplication.centre
        app.useTool("sketch", in: "sketch")
        app.buttons["Top (XY)"].tap(); sleep(1)
        app.useTool("circle", in: "sketch")
        let radius: CGFloat = 14
        app.centre.press(forDuration: 0.3, thenDragTo: app.at(c.x + radius, c.y)); sleep(1)

        // Labels are buttons. Until U1 this queried static texts beginning
        // with "R", which matched the rail's "Revolve" label instead.
        let label = app.buttons.matching(NSPredicate(format: "label MATCHES 'R[0-9.]+'")).firstMatch
        XCTAssertTrue(label.exists, "the circle should have a radius label")
        // The drawn circle spans at most `radius` from the centre in any
        // screen direction (foreshortening only shrinks it).
        let circle = CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)
        XCTAssertFalse(label.frame.intersects(circle), "label \(label.frame) overlaps the circle \(circle)")
    }
}
