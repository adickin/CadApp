import XCTest

/// Adam: "in the app a nice project list you can choose from; in Files, a
/// folder with the projects and one for exports."
final class ProjectsUITests: XCTestCase {
    @MainActor
    func testNewProjectThenBackToTheFirst() throws {
        let app = XCUIApplication.launchFresh(preset: "fingerOnly")
        let projects = app.buttons["chrome.projects"]
        XCTAssertTrue(projects.exists, "the open project's name is in the top bar")
        XCTAssertTrue(projects.label.contains("Untitled"))
        app.addBox()
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists)

        projects.tap(); sleep(2)
        XCTAssertTrue(app.buttons["project.Untitled"].exists, "the project is listed")
        app.buttons["projects.new"].tap(); sleep(2)
        XCTAssertFalse(app.buttons["projects.done"].exists, "a new project opens straight away")
        XCTAssertTrue(projects.label.contains("Untitled 2"))
        XCTAssertFalse(app.buttons["Body 1"].exists, "and it's empty")

        projects.tap(); sleep(2)
        XCTAssertTrue(app.buttons["project.Untitled"].exists)
        XCTAssertTrue(app.buttons["project.Untitled 2"].exists)
        app.buttons["project.Untitled"].tap(); sleep(3)
        XCTAssertTrue(projects.label.contains("Untitled,") || projects.label.hasSuffix("Untitled open"))
        app.showSidebar("Outliner")
        XCTAssertTrue(app.buttons["Body 1"].exists, "the first project's box is back")
        XCTAssertFalse(app.buttons["Undo"].isEnabled, "with its own, fresh undo history")
    }
}
