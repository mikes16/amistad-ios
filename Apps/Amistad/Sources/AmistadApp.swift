import AmistadDesign
import SwiftUI

@main
struct AmistadApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.container)
                .amistadTheme(.amistad)
        }
    }
}
