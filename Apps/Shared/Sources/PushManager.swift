import AccountFeature
import AmistadCore
import AnnouncementsFeature
import Observation
import UIKit
import UserNotifications

#if canImport(FirebaseMessaging)
import FirebaseCore
import FirebaseMessaging
#endif

/// Lo que la pantalla raíz necesita de las notificaciones: el permiso y la que se acaba de tocar.
///
/// Lo implementa `PushManager`; las vistas previas usan `PreviewNotifications`.
@MainActor
protocol PushNotifications: NotificationPermissions {
    /// Las notificaciones que se tocan: la raíz escucha (`listen`) y recibe también la que abrió la app antes de
    /// dibujarse.
    var inbox: NotificationInbox { get }
}

/// Notificaciones: permiso, token y registro del teléfono en la API.
///
/// La sesión (`UserSession`) lo llama como `SessionDevice`: registra el teléfono al entrar y lo da de baja
/// antes de salir.
///
/// La API envía por Firebase Cloud Messaging, así que el token que se registra es el de FCM, no el de APNs.
/// Firebase se enciende solo si la app trae su `GoogleService-Info.plist`; sin él la app funciona igual y
/// el teléfono queda registrado sin token. Es el único archivo que importa Firebase.
@MainActor
@Observable
final class PushManager: NSObject, PushNotifications, SessionDevice {
    private(set) var permission: NotificationPermission = .notDetermined
    @ObservationIgnored let inbox = NotificationInbox()

    @ObservationIgnored private let devices: any DeviceRegistry
    @ObservationIgnored private let session: any SessionStatus
    @ObservationIgnored private var isFirebaseConfigured = false
    @ObservationIgnored private var fcmToken: String?

    init(devices: any DeviceRegistry, session: any SessionStatus) {
        self.devices = devices
        self.session = session
        super.init()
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
            await refreshPermission()
            await syncDevice()
        }
    }

    /// Lee el permiso actual y, si lo hay, pide el token a Apple.
    func refreshPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        permission = NotificationPermission(settings.authorizationStatus)
        if permission == .authorized {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    /// Pide el permiso. Se llama cuando la persona toca «Activar notificaciones», nunca al abrir la app.
    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        await refreshPermission()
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
    ///
    /// La sesión cancela el registro que lanzó al entrar cuando esa sesión se cierra: uno cancelado ya no
    /// llama a la API (y la llamada en camino se corta), para no dejar el teléfono a nombre de la cuenta
    /// anterior.
    func syncDevice() async {
        guard session.isSignedIn, !Task.isCancelled else { return }
        let token = permission == .authorized ? fcmToken : nil
        try? await devices.register(installationId: Installation.id, pushToken: token)
    }

    /// Da de baja el teléfono antes de cerrar sesión, para que la cuenta deje de recibir aquí.
    ///
    /// La salida cancela la baja que pasó su tope: una cancelada ya no llama a la API, para no quitarle el
    /// teléfono a la cuenta que haya entrado después.
    func unregisterDevice() async {
        guard session.isSignedIn, !Task.isCancelled else { return }
        try? await devices.unregister(installationId: Installation.id)
    }

    fileprivate func received(fcmToken: String?) async {
        self.fcmToken = fcmToken
        await syncDevice()
    }
}

private extension NotificationPermission {
    /// El permiso provisional y el temporal cuentan como permiso. Uno que iOS agregue después queda como
    /// `.unknown`: no se ofrece «Abrir Ajustes» ni se manda el token (como antes).
    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional, .ephemeral:
            self = .authorized
        case .notDetermined:
            self = .notDetermined
        case .denied:
            self = .denied
        @unknown default:
            self = .unknown
        }
    }
}

extension PushManager: UNUserNotificationCenterDelegate {
    /// Con la app abierta, la notificación se muestra igual, y quien escucha lo que llega se entera (Servidores vuelve
    /// a pedir mis permisos y solicitudes).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let destination = PushDestination(userInfo: notification.request.content.userInfo)
        Task { @MainActor in
            if let destination { self.inbox.arrived(destination) }
        }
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
            if let destination { self.inbox.received(destination) }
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

/// Notificaciones sin teléfono, para las vistas previas de las apps.
@MainActor
@Observable
final class PreviewNotifications: PushNotifications {
    var permission: NotificationPermission
    @ObservationIgnored let inbox = NotificationInbox()

    init(_ permission: NotificationPermission = .authorized) {
        self.permission = permission
    }

    func refreshPermission() async {}

    func requestPermission() async {
        permission = .authorized
    }
}
