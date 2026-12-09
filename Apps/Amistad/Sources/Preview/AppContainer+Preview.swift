import AccountFeature
import AmistadCore
import AnnouncementsFeature
import EventsFeature
import FamilyFeature
import Foundation
import GroupsFeature
import HomeFeature
import MessagesFeature
import RegistrationFeature

/// Sin red: el contenedor con los repositorios falsos y los almacenes en memoria. Solo para las vistas previas; el
/// código de la app no usa nada de `Preview/`.
extension AppContainer {
    /// Sin red: los repositorios falsos de cada funcionalidad, con sesión. Para vistas previas.
    static var preview: AppContainer {
        let registrations = FakeRegistrationRepository()
        let tickets = FakeTicketsRepository()
        return AppContainer(
            session: FakeAccountSession(isSignedIn: true),
            cardSheet: PreviewCardSheet(),
            ticketStore: MemoryTicketStore(),
            watchStore: MemoryWatchProgressStore(),
            featuresMemory: MemoryFeaturesMemory(),
            updateReminders: MemoryUpdateReminders(),
            storeURL: nil,
            nonces: FixedAppleNonces(),
            notifications: PreviewNotifications(),
            repositories: Repositories(
                home: FakeHomeRepository(),
                announcements: FakeAnnouncementsRepository(),
                preferences: FakeNotificationPreferencesRepository(),
                events: FakeEventsRepository(),
                registration: registrations,
                myRegistrations: registrations,
                tickets: tickets,
                walletPasses: tickets,
                waitlist: tickets,
                messages: FakeMessagesRepository(),
                groups: FakeGroupsRepository(),
                family: FakeFamilyRepository(),
                account: FakeAccountRepository(),
                serviceStatus: FakeServiceStatusRepository()
            ),
            siteURL: URL(string: "https://somosamistad.org")!,
            version: "0.1.0",
            allowsDevToken: true,
            legal: .sample
        )
    }
}
