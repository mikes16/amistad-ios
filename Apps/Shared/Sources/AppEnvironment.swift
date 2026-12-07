import AmistadAPI
import Combine
import UIKit

/// Lo que la app necesita para trabajar, armado una vez al arrancar.
@MainActor
final class AppEnvironment: ObservableObject {
    let session: SessionStore
    let api: GraphQLClient
    let push: PushManager

    /// La última configuración remota que llegó: funciones encendidas, textos legales y ajustes.
    @Published var config: RemoteConfig?

    init(app: ClientApp) {
        let session = SessionStore()
        let api = GraphQLClient(
            configuration: APIConfiguration(endpoint: AppInfo.apiURL, app: app, appVersion: AppInfo.version),
            tokenProvider: session.tokens
        )
        self.session = session
        self.api = api
        self.push = PushManager(api: api, session: session)
    }

    /// Cierra la sesión: primero da de baja el teléfono, mientras el token todavía sirve.
    func signOut() async {
        await push.unregisterDevice()
        session.signOut()
    }

    /// Entra con un token ya emitido y registra el teléfono.
    func signIn(token: String) async {
        session.signIn(token: token)
        await push.syncDevice()
    }
}

/// Recibe de iOS lo que SwiftUI no entrega: el arranque y el token de notificaciones.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let environment = AppEnvironment(app: AppInfo.app)

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        environment.push.start()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        environment.push.didRegister(apnsToken: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Pasa en el simulador sin cuenta de desarrollador: la app sigue, sin token.
    }
}
