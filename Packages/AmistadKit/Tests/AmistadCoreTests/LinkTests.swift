import Foundation
import Testing
@testable import AmistadCore

@Suite("Enlaces de notificaciones y del sitio")
struct LinkTests {
    private let site = URL(string: "https://somosamistad.org")!

    @Test func readsANotification() throws {
        let destination = try #require(PushDestination(userInfo: [
            "type": "event_reminder",
            "id": "ev_1",
            "link": "https://somosamistad.org/e/ev_1",
        ]))
        #expect(destination.kind == .eventReminder)
        #expect(destination.refId == "ev_1")
        #expect(destination.link?.absoluteString == "https://somosamistad.org/e/ev_1")
        #expect(destination.id == "event_reminder:ev_1")

        #expect(PushDestination(userInfo: ["type": "algo_nuevo", "id": "x"])?.kind == .unknown)
        #expect(PushDestination(userInfo: ["type": "announcement"]) == nil)
    }

    @Test func recognizesSitePages() {
        #expect(SiteLink(URL(string: "https://somosamistad.org/a/an_1")!, site: site) == .announcement(id: "an_1"))
        #expect(SiteLink(URL(string: "https://www.somosamistad.org/e/ev_1")!, site: site) == .event(id: "ev_1"))
        #expect(SiteLink(URL(string: "https://somosamistad.org/dar")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://otro.org/a/an_1")!, site: site) == nil)
        #expect(SiteLink(URL(string: "https://somosamistad.org/a/an_1/extra")!, site: site) == nil)
    }

    @Test func webURLOnlyAcceptsAddresses() {
        #expect(webURL(nil) == nil)
        #expect(webURL("") == nil)
        #expect(webURL("no es una dirección") == nil)
        #expect(webURL("https://somosamistad.org")?.host == "somosamistad.org")
    }
}
