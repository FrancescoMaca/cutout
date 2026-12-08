import SwiftUI

@main
struct CutoutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Cutout lives in the island and the menu bar. Its settings window is made by AppEnvironment.
        Settings {
            EmptyView()
        }
    }
}
