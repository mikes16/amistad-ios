import AmistadDesign
import SwiftUI

@main
struct ServidoresApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            StaffRootView()
                .environmentObject(appDelegate.environment)
                .environmentObject(appDelegate.environment.session)
                .environmentObject(appDelegate.environment.push)
                .amistadTheme(.servidores, dark: true)
        }
    }
}
