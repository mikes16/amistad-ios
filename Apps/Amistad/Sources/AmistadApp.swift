import AmistadDesign
import SwiftUI

@main
struct AmistadApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appDelegate.environment)
                .environmentObject(appDelegate.environment.session)
                .environmentObject(appDelegate.environment.push)
                .amistadTheme(.amistad)
        }
    }
}
