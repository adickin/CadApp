import XCTest

final class PanelTests: XCTestCase {
    @MainActor
    func testTabsSwitch() throws {
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        func page() -> String {
            ["TOOL", "FEATURES", "EXTRUSIONS", "INFO"].filter { app.staticTexts[$0].exists }.joined(separator: ",")
        }
        XCTAssertEqual(page(), "TOOL")
        app.buttons["Features"].tap(); sleep(1)
        XCTAssertEqual(page(), "FEATURES")
        app.buttons["Extrusions"].tap(); sleep(1)
        XCTAssertEqual(page(), "EXTRUSIONS")
        app.buttons["Info"].tap(); sleep(1)
        XCTAssertEqual(page(), "INFO")
        app.buttons["Tool"].tap(); sleep(1)
        XCTAssertEqual(page(), "TOOL")
    }

    /// The segmented controls inside a tool page (Fillet's edge mode) take a tap.
    @MainActor
    func testEdgeModeSegmentTakesATap() throws {
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        app.buttons["Box"].tap(); sleep(1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add'")).firstMatch.tap(); sleep(2)
        app.buttons["Fillet"].tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Tap an edge in the viewport"].exists)
        app.buttons["Tap to select"].tap(); sleep(1)
        XCTAssertTrue(app.staticTexts["Tap an edge in the viewport"].exists, "segment did not take the tap")
        app.buttons["All edges"].tap(); sleep(1)
        XCTAssertFalse(app.staticTexts["Tap an edge in the viewport"].exists)
    }
}
