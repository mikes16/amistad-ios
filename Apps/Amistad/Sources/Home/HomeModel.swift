import AmistadAPI
import SwiftUI

/// A dónde se navega desde Inicio.
enum HomeRoute: Hashable {
    case announcements
    case myEvents
    case tickets(MyRegistration)
    case event(EventCard)
}

@MainActor
final class HomeModel: ObservableObject {
    @Published private(set) var feed: HomeFeed?
    @Published private(set) var mine: HomeMine?
    @Published private(set) var errorMessage: String?

    /// Inicio se arma con dos llamadas a la vez: lo público y, con sesión, lo mío.
    func load(api: GraphQLClient, signedIn: Bool) async {
        async let personal = loadMine(api: api, signedIn: signedIn)
        do {
            feed = try await api.home()
            errorMessage = nil
        } catch {
            // Si ya había algo en pantalla se queda; el error solo se muestra con la pantalla vacía.
            if feed == nil {
                errorMessage = error.userMessage
            }
        }
        mine = await personal
    }

    private func loadMine(api: GraphQLClient, signedIn: Bool) async -> HomeMine? {
        guard signedIn else { return nil }
        return try? await api.homeMine()
    }
}

extension HomeFeed {
    /// El evento de la próxima reunión general, para saber sus horarios y cómo llegar.
    var gatheringEvent: EventCard? {
        guard let next = live.nextGathering else { return nil }
        return events.nodes.first { $0.id == next.eventId }
    }

    /// El aviso que se destaca en Inicio: el más reciente si no lo he leído o si es de esta semana.
    var featuredAnnouncement: Announcement? {
        guard let latest = announcements.nodes.first else { return nil }
        if latest.read == false {
            return latest
        }
        let week: TimeInterval = 7 * 24 * 60 * 60
        return Date().timeIntervalSince(latest.sentAt) < week ? latest : nil
    }

    /// Los eventos que se anuncian en Inicio: publicados y que no son la reunión de cada semana.
    var upcomingEvents: [EventCard] {
        events.nodes.filter { $0.status == .published && !$0.isGeneralMeeting }
    }
}
