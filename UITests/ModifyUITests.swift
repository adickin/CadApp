import XCTest

/// ROADMAP.md Phase U11: mirror, pattern, shell, offset face, folders,
/// section and saved views. Since U13 Mirror, Pattern and Shell preview live
/// and ✓ keeps them; a curved face's offset is Push/Pull.
final class ModifyUITests: XCTestCase {
    @MainActor
    private func type(_ keys: [String], in app: XCUIApplication) {
        for key in keys { app.buttons["key.\(key)"].tap() }
        app.buttons["numpad.set"].tap(); sleep(2)
    }

    /// Mirror a box in YZ, joining both: one step in History.
    @MainActor
    func testMirror() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("mirror", in: "modify")
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Mirror (joined)"].exists)
    }

    /// Pattern: the step is there as the tool opens; the spacing changes it.
    @MainActor
    func testPatternFollowsItsSettings() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.useTool("pattern", in: "modify")
        XCTAssertTrue(app.descendants(matching: .any)["patternArrow"].exists, "a spacing arrow")
        app.buttons["field.Spacing"].tap(); sleep(1)
        type(["5", "0"], in: app)
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Pattern 3 × 50.0"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove step").count, 2, "one pattern step, changed in place")
    }

    /// Shell: pick the top face, Shell -- hollowed at once.
    @MainActor
    func testShell() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.centre.tap(); sleep(1) // the top face
        app.useTool("shell", in: "modify")
        app.done()
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Shell 1.0"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'shell'")).firstMatch.exists, "no failure message")
    }

    /// A curved face under Push/Pull is offset (U13: was the Offset Face
    /// tool): the cylinder's side, framed at the centre.
    @MainActor
    func testPushPullOffsetsACurvedFace() throws {
        let app = XCUIApplication.launchFresh()
        app.useTool("cylinder", in: "create")
        app.done()
        app.centre.tap(); sleep(1)
        let picked = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("Body 1") }
        XCTAssertTrue(app.staticTexts["Curved face of Body 1"].exists, "the side of the cylinder; picked: \(picked)")
        app.useTool("pushPull", in: "modify")
        XCTAssertTrue(app.descendants(matching: .any)["offsetFaceArrow"].exists)
        app.buttons["offsetFaceArrow.value"].tap(); sleep(1)
        type(["2"], in: app)
        app.showSidebar("History")
        XCTAssertTrue(app.staticTexts["Offset face 2.0"].exists)
    }

    /// Group two bodies into a folder; hiding the folder hides both.
    @MainActor
    func testGroupIntoAFolder() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.addBox()
        app.showSidebar("Outliner")
        app.buttons["Body 1"].tap(); sleep(1) // Body 2 was selected; add Body 1
        app.buttons["smart.group"].tap(); sleep(1) // all five fit since U13 merged Combine: no More
        XCTAssertTrue(app.staticTexts["folder.Folder 1"].exists)
        app.buttons["Hide Folder 1"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["Show Folder 1"].exists)
    }

    /// Section on and off; a saved view lists and restores.
    @MainActor
    func testSectionAndSavedView() throws {
        let app = XCUIApplication.launchFresh()
        app.addBox()
        app.buttons["Section"].tap(); sleep(1)
        XCTAssertTrue(app.descendants(matching: .any)["sectionArrow"].exists)
        app.buttons["Section X"].tap(); sleep(1)
        app.showSidebar("Outliner")
        app.buttons["Save Current View"].tap(); sleep(1)
        XCTAssertTrue(app.buttons["view.View 1"].exists)
        app.buttons["End section"].tap(); sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["sectionArrow"].exists)
        app.buttons["view.View 1"].tap(); sleep(1)
        XCTAssertTrue(app.descendants(matching: .any)["sectionArrow"].exists, "the view brings its section back")
    }
}
