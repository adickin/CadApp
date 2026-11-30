import XCTest
import CadKernel
@testable import CadApp

/// Screenshots of the panels and chrome, for looking at a layout change
/// (HANDOFF 6.5) -- written to `$APP_SCREENSHOTS` (pass
/// `TEST_RUNNER_APP_SCREENSHOTS=<folder>` to xcodebuild), else the app's
/// temporary folder. Asserts only that each state was reached.
@MainActor
final class PanelGalleryTests: XCTestCase {
    private func shot(_ app: AppHarness, _ name: String) async throws {
        try await app.settle()
        try await Task.sleep(for: .milliseconds(350)) // SwiftUI's own animations
        print("SCREENSHOT", app.screenshot(name).path)
    }

    func testGallery() async throws {
        let app = try await launchApp(preset: .fingerOnly)
        try await app.use(.box)
        try await shot(app, "01-box-tool")
        try await app.done()
        try await shot(app, "02-box-selected-smart-menu")
        try await app.use(.move)
        try await shot(app, "03-move")
        try await app.done()
        try await app.use(.pattern)
        try await shot(app, "04-pattern")
        try await app.cancel()
        try await app.use(.mirror)
        try await shot(app, "05-mirror")
        try await app.cancel()

        try await app.sketchOnGround()
        try await shot(app, "06-sketch-line-armed")
        try await app.use(.rectangle)
        try await shot(app, "07-sketch-rectangle-tool")
        try await app.drag(from: CGPoint(x: app.centre.x - 60, y: app.centre.y - 40), to: CGPoint(x: app.centre.x + 60, y: app.centre.y + 40))
        try await shot(app, "08-sketch-a-rectangle")
        try await app.use(.text)
        try await app.tap(CGPoint(x: app.centre.x, y: app.centre.y + 90))
        try await shot(app, "09-sketch-text-selected")
    }
}
