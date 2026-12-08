import AccountFeature
import AmistadCore
import Foundation
import StaffFeature

/// Sin red: el contenedor con los repositorios falsos y los almacenes en memoria. Solo para las vistas previas; el
/// código de la app no usa nada de `Preview/`.
extension AppContainer {
    /// Sin red: los repositorios falsos, con sesión. Para vistas previas.
    static var preview: AppContainer {
        AppContainer(
            session: FakeAccountSession(isSignedIn: true),
            nonces: FixedAppleNonces(),
            notifications: PreviewNotifications(.notDetermined),
            account: FakeAccountRepository(),
            serviceStatus: FakeServiceStatusRepository(),
            updateReminders: MemoryUpdateReminders(),
            storeURL: nil,
            staff: FakeStaffRepository(),
            rosterStore: MemoryRosterStore(),
            profileStore: MemoryProfileStore(),
            scanStore: MemoryScanStore(),
            chargeStore: MemoryPendingChargeStore(),
            presenceStore: MemoryAccountPresence(),
            crypto: PreviewTicketCrypto(),
            deviceId: nil,
            siteURL: URL(string: "https://somosamistad.org")!,
            allowsDevToken: true,
            legal: .sample
        )
    }
}
