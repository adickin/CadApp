import SwiftUI

@main
struct CadAppApp: App {
    init() {
        // UI tests start from default settings, not whatever the last run
        // left in UserDefaults (input preset, sidebar, panel style, usage).
        if ProcessInfo.processInfo.arguments.contains("-freshSettings") {
            for key in ["inputPreset", "pencilSeen", "toolUsage", "panelStyle", "sidebarOpen", "historyFilter", "hotkeys", "lastTextFont", "currentProject",
                        "panelOffset.toolPanel", "panelOffset.toolSheet", "panelOffset.smartMenu", "material"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        // `-inputPreset fingerOnly` etc.: UI tests pick a preset without
        // driving the menu (a SwiftUI Menu's items time out under XCUITest).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-inputPreset"), i + 1 < args.count {
            UserDefaults.standard.set(args[i + 1], forKey: "inputPreset")
        }
    }

    static let hostingAppTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        && !ProcessInfo.processInfo.arguments.contains("-freshDocument")

    var body: some Scene {
        WindowGroup {
            // Hosting the app tests (CadAppTests): they build their own
            // windows and models, so the app's own stays empty and never
            // touches the real projects.
            if Self.hostingAppTests {
                Color.clear
            } else {
                ContentView()
            }
        }
    }
}
