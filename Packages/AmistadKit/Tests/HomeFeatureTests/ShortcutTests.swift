import AmistadCore
import Foundation
import Testing
@testable import HomeFeature

/// Los atajos de «Conoce Amistad»: una ruta de la app abre en la app, una dirección sin esquema abre con `https://`, uno
/// sin a dónde ir no se pinta, y «Dar» se va con `giving` apagada.
@Suite("Inicio: los atajos")
struct ShortcutTests {
    private let site = URL(string: "https://somosamistad.org")!

    private func content(_ links: [String], giving: Bool = true, signedIn: Bool = true) -> HomeContent {
        let sample = RemoteConfig.sample
        let config = RemoteConfig(
            version: 1,
            maintenance: sample.maintenance,
            update: nil,
            features: Features(familySharing: true, giving: giving, groups: true, guestRegistration: true, registration: true, wallet: true),
            home: HomeConfig(shortcuts: links.map { HomeShortcut(link: $0, label: LocalizedText(es: $0)) }),
            texts: sample.texts
        )
        let feed = HomeFeed.sample
        let withConfig = HomeFeed(
            live: feed.live, announcements: feed.announcements, messages: feed.messages, seriesList: feed.seriesList,
            events: feed.events, groups: feed.groups, config: config
        )
        return HomeContent(feed: withConfig, mine: nil, now: Sample.now, site: site, isSignedIn: signedIn)
    }

    @Test func eachShortcutGoesWhereItSays() {
        let tiles = content(["/eventos/ev_1", "somosamistad.org/conoce", "ejemplo.org/dar", "https://www.youtube.com/@amistad"]).shortcuts
        #expect(tiles.map(\.target) == [
            .event(id: "ev_1"),
            .web(URL(string: "https://somosamistad.org/conoce")!),
            .web(URL(string: "https://ejemplo.org/dar")!),
            .web(URL(string: "https://www.youtube.com/@amistad")!),
        ])
    }

    @Test func aShortcutWithNowhereToGoIsNotDrawnAndTheOthersKeepTheirColor() {
        let tiles = content(["", "javascript:alert(1)", "/familia"]).shortcuts
        #expect(tiles.map(\.index) == [2])
        #expect(tiles.map(\.target) == [.family])
    }

    @Test func withGivingOffTheGiveShortcutIsNotOffered() {
        let links = ["https://somosamistad.org/dar", "/dar/en-linea", "https://somosamistad.org/conoce"]
        #expect(content(links, giving: true).shortcuts.count == 3)
        let off = content(links, giving: false).shortcuts
        #expect(off.map(\.label) == ["https://somosamistad.org/conoce"])
    }
}
