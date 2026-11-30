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
        let badge = app.staticTexts["gridStep"].frame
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
        app.done()
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["plane.Plane 1"].exists)
        // The new plane is selected; Sketch starts on it directly.
        app.buttons["Hide sidebar"].tap(); sleep(1)
        app.useTool("sketch", in: "sketch")
        XCTAssertTrue(app.buttons["Finish Sketch"].exists)
    }

    /// Fillet's Fillet / Chamfer choice (U13: Chamfer is no longer a tool of
    /// its own) -- a drop-down in the panel's one row since Adam asked for one.
    @MainActor
    func testFilletChamferDropDownTakesATap() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("fillet", in: "modify")
        XCTAssertTrue(app.buttons["field.Radius"].exists)
        app.buttons["fillet.kind"].tap(); sleep(1)
        app.buttons["fillet.kind.Chamfer"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["field.Distance"].exists, "the drop-down did not take the tap")
        XCTAssertEqual(app.buttons["fillet.kind"].value as? String, "Chamfer")
        app.buttons["fillet.kind"].tap(); sleep(1)
        app.buttons["fillet.kind.Fillet"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["field.Radius"].exists)
    }

    /// Adam (U13): on iPhone, opening a tool puts the sidebar away so the
    /// panel's settings all fit.
    @MainActor
    func testOpeningAToolClosesTheSidebarOnIPhone() throws {
        let app = XCUIApplication.launchFresh()
        app.buttons["Show sidebar"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Outliner"].exists)
        app.useTool("box", in: "create")
        XCTAssertFalse(app.buttons["Outliner"].exists, "the sidebar closed")
        XCTAssertTrue(app.buttons["field.Height (Z)"].isHittable, "all three sizes in reach")
    }

    /// U13: the rail is Sketch, Create and Measure -- no Modify / Arrange
    /// flyouts -- and in a sketch it's the sketch tools, one tap each.
    @MainActor
    func testRailIsSlimAndSketchToolsAreOneTap() throws {
        let app = XCUIApplication.launchFresh()
        XCTAssertTrue(app.buttons["rail.sketch"].exists)
        XCTAssertTrue(app.buttons["rail.create"].exists)
        XCTAssertTrue(app.buttons["rail.measure"].exists)
        XCTAssertFalse(app.buttons["rail.modify"].exists)
        XCTAssertFalse(app.buttons["rail.arrange"].exists)
        app.useTool("sketch", in: "sketch")
        app.buttons["Top (XY)"].tap(); sleep(1)
        for id in ["tool.select", "tool.line", "tool.circle", "tool.arc", "tool.trim"] {
            XCTAssertTrue(app.buttons[id].exists, id)
        }
        XCTAssertFalse(app.buttons["tool.arcCenter"].exists, "one Arc tool")
        app.buttons["tool.arc"].tap(); sleep(1)
        app.buttons["Centre"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Drag centre to start, then touch where it ends."].exists, "the arc's centre form")
    }
}
