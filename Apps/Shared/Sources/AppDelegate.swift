import AmistadAPI
import AnnouncementsFeature
import UIKit

/// Las piezas reales que comparten las dos apps y que no son de ninguna funcionalidad: la sesión guardada,
/// el cliente de la API y las notificaciones. Se arman una vez, al arrancar.
@MainActor
struct LiveServices {
    let api: GraphQLClient
    let push: PushManager
    let session: AppSession

    init() {
        let store = SessionStore()
        let api = GraphQLClient(
            configuration: APIConfiguration(endpoint: AppInfo.apiURL, app: AppInfo.app, appVersion: AppInfo.version),
            tokenProvider: store.tokens
        )
        let push = PushManager(devices: AnnouncementsFeature.liveDeviceRegistry(api: api), session: store)
        self.api = api
        self.push = push
        session = AppSession(store: store, push: push)
    }
}

/// Recibe de iOS lo que SwiftUI no entrega: el arranque y el token de notificaciones.
///
/// Cada app define su `AppContainer` con un `init(live:)`; este archivo es el mismo para las dos.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let services = LiveServices()
    /// Lo que la app necesita para trabajar. Viaja a las vistas por `.environment`.
    private(set) lazy var container = AppContainer(live: services)

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        services.push.start()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        services.push.didRegister(apnsToken: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Pasa en el simulador sin cuenta de desarrollador: la app sigue, sin token.
    }
}
