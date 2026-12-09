import Foundation
import Testing
@testable import AmistadCore

/// Una notificación tocada con la app cerrada llega antes de que la raíz se dibuje: no se pierde.
@MainActor
@Suite("Notificaciones: la que abrió la app")
struct NotificationInboxTests {
    private let event = PushDestination(kind: .eventChange, refId: "ev_1", link: nil)
    private let announcement = PushDestination(kind: .announcement, refId: "an_1", link: nil)

    @Test func whatArrivesBeforeTheRootListensIsDeliveredOnceItDoes() {
        let inbox = NotificationInbox()
        inbox.received(event)
        var opened: [PushDestination] = []
        inbox.listen { opened.append($0) }
        #expect(opened == [event])
        // Una sola vez: otra raíz que escucha no la vuelve a abrir.
        inbox.listen { opened.append($0) }
        #expect(opened == [event])
    }

    @Test func whatArrivesWhileListeningIsDeliveredRightAway() {
        let inbox = NotificationInbox()
        var opened: [PushDestination] = []
        inbox.listen { opened.append($0) }
        inbox.received(announcement)
        inbox.received(event)
        #expect(opened == [announcement, event])
        // Ya se entregaron: al dejar de escuchar y volver, no se repiten.
        inbox.stopListening()
        inbox.listen { opened.append($0) }
        #expect(opened == [announcement, event])
    }

    @Test func withoutARootItWaitsForTheNextOneAndKeepsTheLastTap() {
        let inbox = NotificationInbox()
        var opened: [PushDestination] = []
        inbox.listen { opened.append($0) }
        inbox.stopListening()
        inbox.received(announcement)
        inbox.received(event)
        #expect(opened.isEmpty)
        inbox.listen { opened.append($0) }
        #expect(opened == [event])
    }
}
