import AccountFeature
import AmistadAPI
import AnnouncementsFeature
import UIKit

/// Las piezas reales que comparten las dos apps y que no son de ninguna funcionalidad: la sesión, el
/// cliente de la API y las notificaciones. Se arman una vez, al arrancar, y la sesión guardada se restaura
/// aquí.
@MainActor
struct LiveServices {
    let api: GraphQLClient
    let push: PushManager
    let session: UserSession
    let nonces: any AppleNonceProviding
    /// Lleva lo que el cliente de la API ve de las compuertas (mantenimiento, versión) a la compuerta de la app, que arma
    /// el contenedor después.
    let gates: GateRelay

    init() {
        let authenticator = SupabaseAuthenticator(
            url: AppInfo.supabaseURL,
            anonKey: AppInfo.supabaseAnonKey,
            callbackURL: AppInfo.authCallbackURL,
            allowsDevToken: AppInfo.allowsDevToken
        )
        let session = UserSession(authenticator: authenticator)
        let gates = GateRelay()
        let api = GraphQLClient(
            configuration: APIConfiguration(endpoint: AppInfo.apiURL, app: AppInfo.app, appVersion: AppInfo.version),
            tokenProvider: AccountFeature.tokenProvider(for: session),
            gateObserver: { [gates] signal in
                Task { @MainActor in gates.gate?.observed(signal) }
            }
        )
        let push = PushManager(devices: AnnouncementsFeature.liveDeviceRegistry(api: api), session: session)
        // El registro del teléfono necesita la API, y la API necesita el token de la sesión: se conectan al final.
        session.attach(device: push)
        self.api = api
        self.push = push
        self.session = session
        self.gates = gates
        nonces = AccountFeature.liveNonces()
    }

    /// Los datos protegidos del teléfono ya se pueden leer (pasó el primer desbloqueo).
    var isProtectedDataAvailable: Bool {
        UIApplication.shared.isProtectedDataAvailable
    }
}

/// Lleva lo que el cliente de la API ve de las compuertas a la compuerta de la app (`ServiceGateViewModel`): el cliente
/// se arma antes que el contenedor, que arma la compuerta y la conecta aquí.
@MainActor
final class GateRelay {
    weak var gate: ServiceGateViewModel?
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
