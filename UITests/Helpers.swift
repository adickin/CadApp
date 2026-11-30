import XCTest

/// Shared steps for the layout (ROADMAP.md Phase U2, slimmed in U13): the rail
/// has Sketch, a Create flyout (`rail.create` -> `tool.<id>`) and Measure; in
/// a sketch it's a strip of the sketch tools (`tool.<id>`). Tools that act on
/// a selection come from the Smart menu (`smart.<id>`) or command search.
/// Every tool panel ends with ✓ (`panel.done`) or ✕ (`panel.cancel`).
/// Landscape iPhone 17 Pro simulator, 874x402; the canvas fills the screen,
/// so its centre is the screen's.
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

    /// `group`: "create" (the rail's flyout), "sketch" (the Sketch button, or
    /// a tool on the sketch strip), anything else -- a tool that acts on the
    /// selection: the Smart menu, else command search.
    @MainActor
    func useTool(_ id: String, in group: String) {
        switch group {
        case "create":
            buttons["rail.create"].tap(); sleep(1)
            buttons["tool.\(id)"].tap()
        case "sketch":
            let button = buttons[id == "sketch" ? "rail.sketch" : "tool.\(id)"]
            // The sketch strip scrolls on a phone: bring the tool into view
            // (the keyboard or the strip's end can hide it).
            let strip = scrollViews.containing(.button, identifier: button.identifier).firstMatch
            let screen = windows.firstMatch.frame.insetBy(dx: 0, dy: 20)
            for _ in 0..<4 where strip.exists && !screen.contains(button.frame) {
                if button.frame.midY < strip.frame.midY { strip.swipeDown() } else { strip.swipeUp() }
                sleep(1)
            }
            button.tap()
        default:
            if buttons["smart.\(id)"].exists {
                buttons["smart.\(id)"].tap()
            } else {
                buttons["Search tools"].tap(); sleep(1)
                textFields["search.field"].typeText("\(id)\n")
            }
        }
        sleep(1)
    }

    /// A tap on empty canvas that's never under the Smart menu (which runs
    /// along the top, centred, and widened with its grip -- (600, 60) landed
    /// on its Delete) nor the keyboard: puts the keyboard away and clears
    /// the selection. Sidebar closed.
    /// With the keyboard up, the view controls ride up above it -- onto
    /// that spot -- so the keyboard goes first, by its Return key.
    @MainActor
    func tapClear() {
        if keyboards.firstMatch.exists {
            let key = keyboards.buttons.matching(NSPredicate(format: "label IN[c] {'return', 'done', 'go'}")).firstMatch
            if key.exists { key.tap(); sleep(1) }
        }
        // Still up (no Return key): a spot right of the Smart menu, under the top bar.
        at(keyboards.firstMatch.exists ? 650 : 820, keyboards.firstMatch.exists ? 105 : 130).tap(); sleep(1)
    }

    /// The tool panel's ✓.
    @MainActor
    func done() {
        buttons["panel.done"].tap(); sleep(2)
    }

    @MainActor
    func addBox() {
        useTool("box", in: "create")
        done()
    }

    /// A sketch on the ground grid seen from straight above, so screen
    /// directions are the plane's: double-tap the grid (U13: it only looks),
    /// then Sketch on Top (XY). The canvas centre must be empty.
    @MainActor
    func sketchOnGrid() {
        centre.doubleTap(); sleep(2)
        useTool("sketch", in: "sketch")
        buttons["Top (XY)"].tap(); sleep(1)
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
