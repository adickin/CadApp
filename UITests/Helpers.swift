import XCTest

/// Shared steps for the U2 layout (ROADMAP.md Phase U2): tools live in rail
/// flyouts (`rail.<group>` -> `tool.<id>`), the Outliner/History in a sidebar
/// toggled from the top bar. Landscape iPhone 17 Pro simulator, 874x402;
/// the canvas fills the screen, so its centre is the screen's.
extension XCUIApplication {
    static let centre = CGPoint(x: 437, y: 201)

    @MainActor
    /// `preset` is an `InputPresetSetting` raw value ("fingerOnly", "touchAndPen").
    static func launchFresh(preset: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-freshDocument", "-freshSettings"] + (preset.map { ["-inputPreset", $0] } ?? [])
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        return app
    }

    func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    var centre: XCUICoordinate { at(Self.centre.x, Self.centre.y) }

    @MainActor
    func useTool(_ id: String, in group: String) {
        buttons["rail.\(group)"].tap(); sleep(1)
        buttons["tool.\(id)"].tap(); sleep(1)
    }

    @MainActor
    func addBox() {
        useTool("box", in: "create")
        buttons["Add Box"].tap(); sleep(2)
    }

    /// Opens the sidebar (if closed) on the given page.
    @MainActor
    func showSidebar(_ page: String) {
        if !otherElements["sidebar"].exists && !buttons["Outliner"].exists {
            buttons["Show sidebar"].tap(); sleep(1)
        }
        buttons[page].tap(); sleep(1)
    }

    /// The dimension labels on the canvas (they're buttons: tap to select).
    var dimensionLabels: XCUIElementQuery {
        buttons.matching(NSPredicate(format: "label MATCHES 'R?[0-9.]+'"))
    }
}
