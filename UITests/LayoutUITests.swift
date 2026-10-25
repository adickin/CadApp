import XCTest

/// ROADMAP.md Phase U2: the layout. UI design doc SS12: "the canvas uses at
/// least 85% of the screen" -- measured here as the screen minus the chrome
/// clusters (they don't overlap each other), with nothing selected and no
/// tool running.
final class LayoutUITests: XCTestCase {
    @MainActor
    func testCanvasShareIsAtLeast85Percent() throws {
        let app = XCUIApplication.launchFresh()
        let screen = app.windows.firstMatch.frame
        let chrome = ["chrome.topLeading", "chrome.topTrailing", "chrome.rail", "chrome.viewControls", "chrome.viewOptions"]
            .map { app.descendants(matching: .any)[$0].firstMatch.frame }
        let badge = app.staticTexts["Units: millimetres"].frame
        let covered = (chrome + [badge]).reduce(0) { $0 + $1.width * $1.height }
        let share = 1 - covered / (screen.width * screen.height)
        print("CANVAS-SHARE \(screen.size): \(String(format: "%.1f", share * 100))% (chrome \(chrome))")
        XCTAssertGreaterThanOrEqual(share, 0.85)
    }

    @MainActor
    func testFlyoutSidebarAndViewControls() throws {
        let app = XCUIApplication.launchFresh()
        XCTAssertFalse(app.buttons["tool.box"].exists)
        app.buttons["rail.create"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["tool.box"].exists)
        XCTAssertTrue(app.buttons["tool.plane"].exists)
        app.at(700, 330).tap(); sleep(1) // a canvas tap closes the flyout
        XCTAssertFalse(app.buttons["tool.box"].exists)

        XCTAssertFalse(app.buttons["Outliner"].exists, "the sidebar starts collapsed")
        app.buttons["Show sidebar"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Outliner"].exists)
        XCTAssertTrue(app.buttons["plane.Top (XY)"].exists)
        app.buttons["Hide sidebar"].tap(); sleep(1)

        app.buttons["Perspective"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Orthographic"].exists)
        app.buttons["Views"].tap(); sleep(1)
        app.buttons["Top"].tap(); sleep(1)
        app.buttons["Home"].tap(); sleep(1)

    }

    /// The Plane tool adds a construction plane that the Outliner lists and
    /// a sketch can be started on.
    @MainActor
    func testConstructionPlane() throws {
        let app = XCUIApplication.launchFresh()
        app.useTool("plane", in: "create")
        app.buttons["Add Plane"].tap(); sleep(2)
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["plane.Plane 1"].exists)
        // The new plane is selected; Sketch starts on it directly.
        app.buttons["Hide sidebar"].tap(); sleep(1)
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
    }

    /// Fillet's edge mode segment takes a tap (Phase 6k), inside the panel.
    @MainActor
    func testEdgeModeSegmentTakesATap() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("fillet", in: "modify")
        XCTAssertFalse(app.staticTexts["Tap an edge in the viewport"].exists)
        app.buttons["Tap to select"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Tap an edge in the viewport"].exists, "segment did not take the tap")
        app.buttons["All edges"].tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Tap an edge in the viewport"].exists)
    }
}
