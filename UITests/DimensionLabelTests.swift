import XCTest

/// ROADMAP.md Phase 6l: "if I draw a small circle the UI radius overlaps the
/// entire thing". Landscape points on the iPhone 17 Pro simulator.
final class DimensionLabelTests: XCTestCase {
    private let cx: CGFloat = 367, cy: CGFloat = 201

    @MainActor
    func testSmallCircleRadiusLabelSitsOutsideTheCircle() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-freshDocument"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        app.buttons["Sketch"].tap(); sleep(1)
        app.buttons["Top (XY)"].tap(); sleep(1)
        app.buttons["Circle"].tap(); sleep(1)
        let radius: CGFloat = 14
        at(cx, cy).press(forDuration: 0.3, thenDragTo: at(cx + radius, cy)); sleep(1)

        // Labels are buttons (tap to select). Until U1 this queried static
        // texts beginning with "R" -- which matched the rail's "Revolve"
        // label, so the assertions below never looked at the radius label.
        let label = app.buttons.matching(NSPredicate(format: "label MATCHES 'R[0-9.]+'")).firstMatch
        XCTAssertTrue(label.exists, "the circle should have a radius label")
        // The drawn circle spans at most `radius` from the centre in any
        // screen direction (foreshortening only shrinks it).
        let circle = CGRect(x: cx - radius, y: cy - radius, width: 2 * radius, height: 2 * radius)
        XCTAssertFalse(label.frame.intersects(circle), "label \(label.frame) overlaps the circle \(circle)")
    }
}
