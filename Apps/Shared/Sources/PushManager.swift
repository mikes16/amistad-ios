import AmistadAPI
import Combine
import UIKit
import UserNotifications

#if canImport(FirebaseMessaging)
import FirebaseCore
import FirebaseMessaging
#endif

/// Una notificación que la persona tocó. La API manda en `data`: `type`, `id`, `title` y `link`.
struct PushDestination: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable {
        case announcement
        case eventReminder = "event_reminder"
        case registrationUpdate = "registration_update"
        case eventChange = "event_change"
        case family
        case staff
        case unknown
    }

    let kind: Kind
    /// Id de lo que anuncia: el aviso, el evento, el registro o la familia.
    let refId: String
    /// La misma página en el sitio, por si la app todavía no tiene esa pantalla.
    let link: URL?

    var id: String { "\(kind.rawValue):\(refId)" }

    init?(userInfo: [AnyHashable: Any]) {
        guard let type = userInfo["type"] as? String, let refId = userInfo["id"] as? String else {
            return nil
        }
        kind = Kind(rawValue: type) ?? .unknown
        self.refId = refId
        link = webURL(userInfo["link"] as? String)
    }
}

/// Notificaciones: permiso, token y registro del teléfono en la API.
///
/// La API envía por Firebase Cloud Messaging, así que el token que se registra es el de FCM, no el de APNs.
/// Firebase se enciende solo si la app trae su `GoogleService-Info.plist`; sin él la app funciona igual y
/// el teléfono queda registrado sin token.
@MainActor
final class PushManager: NSObject, ObservableObject {
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// La notificación que se acaba de tocar; la pantalla raíz la abre y la limpia.
    @Published var opened: PushDestination?

    private let api: GraphQLClient
    private let session: SessionStore
    private var isFirebaseConfigured = false
    private var fcmToken: String?

    init(api: GraphQLClient, session: SessionStore) {
        self.api = api
        self.session = session
        super.init()
    }

    /// Hay permiso para mostrar notificaciones.
    var isAuthorized: Bool {
        switch authorization {
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
    }

    /// Se llama una vez, cuando la app termina de arrancar.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        #if canImport(FirebaseMessaging)
        if Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil {
            FirebaseApp.configure()
            Messaging.messaging().delegate = self
            isFirebaseConfigured = true
        }
        #endif
        Task {
            await refreshAuthorization()
            await syncDevice()
        }
    }

    /// Lee el permiso actual y, si lo hay, pide el token a Apple.
    func refreshAuthorization() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = settings.authorizationStatus
        if isAuthorized {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    /// Pide el permiso. Se llama cuando la persona toca «Activar notificaciones», nunca al abrir la app.
    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        await refreshAuthorization()
        await syncDevice()
    }

    /// Apple entregó el token del teléfono: Firebase lo cambia por el suyo.
    func didRegister(apnsToken: Data) {
        #if canImport(FirebaseMessaging)
        if isFirebaseConfigured {
            Messaging.messaging().apnsToken = apnsToken
        }
        #endif
    }

    /// Registra este teléfono con la cuenta. La API lo pide con sesión: sin sesión no hace nada.
    func syncDevice() async {
        guard session.isSignedIn else { return }
        _ = try? await api.registerDevice(installationId: Installation.id, pushToken: isAuthorized ? fcmToken : nil)
    }

    /// Da de baja el teléfono antes de cerrar sesión, para que la cuenta deje de recibir aquí.
    func unregisterDevice() async {
        guard session.isSignedIn else { return }
        _ = try? await api.unregisterDevice(installationId: Installation.id)
    }

    fileprivate func received(fcmToken: String?) async {
        self.fcmToken = fcmToken
        await syncDevice()
    }
}

extension PushManager: UNUserNotificationCenterDelegate {
    /// Con la app abierta, la notificación se muestra igual.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    /// La persona tocó la notificación.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let destination = PushDestination(userInfo: response.notification.request.content.userInfo)
        Task { @MainActor in
            self.opened = destination
        }
        completionHandler()
    }
}

#if canImport(FirebaseMessaging)
extension PushManager: MessagingDelegate {
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        Task { @MainActor in
            await self.received(fcmToken: fcmToken)
        }
    }
}
#endif
