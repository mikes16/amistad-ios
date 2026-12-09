import AmistadCore
import Foundation
import Testing
@testable import AnnouncementsFeature

/// Un aviso lleva a su evento, sus direcciones se pueden tocar y se comparte con su página del sitio.
@MainActor
@Suite("Avisos: el evento y los enlaces")
struct AnnouncementLinksTests {
    private let site = URL(string: "https://somosamistad.org")!

    private func announcement(eventId: String?, body: String, link: String = "https://somosamistad.org/a/an_9") -> Announcement {
        Announcement(
            id: "an_9", title: LocalizedText(es: "Retiro"), body: LocalizedText(es: body), categoryId: nil, categoryName: nil,
            eventId: eventId, link: link, read: true, sentAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func model(_ announcement: Announcement, signedIn: Bool = true) -> AnnouncementDetailViewModel {
        AnnouncementDetailViewModel(
            id: announcement.id, announcement: announcement, repository: FakeAnnouncementsRepository(),
            session: FixedSession(isSignedIn: signedIn), site: site
        )
    }

    @Test func anAnnouncementOfAnEventLeadsToTheEventInTheApp() {
        #expect(model(announcement(eventId: "ev_2", body: "x")).eventTarget == .event(id: "ev_2"))
        #expect(model(announcement(eventId: nil, body: "x")).eventTarget == nil)
        #expect(model(announcement(eventId: "", body: "x")).eventTarget == nil)
    }

    @Test func theAddressesOfTheBodyCanBeTouchedAndThoseOfTheAppOpenInTheApp() throws {
        let model = model(announcement(eventId: nil, body: "Regístrate: https://somosamistad.org/eventos/ev_3 o www.ejemplo.org."))
        let detail = try #require(model.state.value)
        let links = detail.bodyParts.compactMap { part -> URL? in
            if case .link(_, let url) = part { return url }
            return nil
        }
        #expect(links == [URL(string: "https://somosamistad.org/eventos/ev_3")!, URL(string: "https://www.ejemplo.org")!])
        #expect(model.target(for: links[0]) == .event(id: "ev_3"))
        #expect(model.target(for: links[1]) == .web(links[1]))
        #expect(model.target(for: URL(string: "mailto:hola@somosamistad.org")!) == .web(URL(string: "mailto:hola@somosamistad.org")!))
    }

    @Test func itIsSharedWithItsPageOnTheSite() throws {
        #expect(try #require(model(announcement(eventId: nil, body: "x")).state.value).shareURL == URL(string: "https://somosamistad.org/a/an_9"))
        #expect(try #require(model(announcement(eventId: nil, body: "x", link: "")).state.value).shareURL == nil)
    }
}
