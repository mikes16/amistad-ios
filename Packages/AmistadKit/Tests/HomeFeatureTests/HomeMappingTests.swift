import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
import XCTest
@testable import AmistadAPI
@testable import HomeFeature

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
private func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

@Suite("Inicio: operaciones y mapeo")
struct HomeOperationTests {
    @Test func operationsShipWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.home.bundle) == ["Home", "HomeMine"])
        #expect(try Operations.home.document().hasPrefix("query Home("))
        #expect(try Operations.homeMine.document().hasPrefix("query HomeMine {"))
    }

    @Test func whatTheAppDoesNotUseIsNotAsked() throws {
        let home = try Operations.home.document()
        for field in ["sections", "settings", "supportPhone", "youtubePlaylistId", "icon"] {
            #expect(!home.contains(field), "Inicio no pide \(field): la app no lo usa")
        }
        for field in ["language", "hasStaffAccess", "hasPanelAccess"] {
            #expect(try !Operations.homeMine.document().contains(field))
        }
    }

    @Test func fullHomeResponseMaps() throws {
        let feed = try response("Home.full", as: HomeDTO.self).toDomain()
        #expect(feed.live.nextGathering != nil)
        #expect(feed.announcements.nodes.count == 1)
        #expect(feed.announcements.nodes[0].categoryName != nil)
        #expect(feed.messages.nodes.count == 1)
        #expect(feed.events.nodes[0].location?.mapsUrl != nil)
        #expect(feed.events.nodes[0].days.count == 1)
        #expect(feed.events.nodes[0].startsOn == CalendarDay(year: 2026, month: 12, day: 13))
        #expect(feed.groups.nodes.count == 1)
        #expect(feed.config.update != nil)
        #expect(feed.config.home.shortcuts.count == 1)
    }

    @Test func minimalHomeResponseMaps() throws {
        let feed = try response("Home.minimal", as: HomeDTO.self).toDomain()
        #expect(feed.live.nextGathering == nil)
        #expect(feed.live.watchUrl == nil)
        // Cada lista trae un elemento con todo lo opcional en null.
        #expect(feed.announcements.nodes.count == 1)
        #expect(feed.announcements.nodes.first?.categoryName == nil)
        #expect(feed.announcements.unreadCount == nil)
        #expect(feed.messages.nodes.count == 1)
        #expect(feed.messages.nodes.first?.publishedAt == nil)
        #expect(feed.seriesList.nodes.count == 1)
        #expect(feed.seriesList.nodes.first?.coverUrl == nil)
        #expect(feed.events.nodes.count == 1)
        #expect(feed.events.nodes.first?.location == nil)
        #expect(feed.events.nodes.first?.days.first?.startTime == nil)
        #expect(feed.groups.nodes.count == 1)
        #expect(feed.groups.nodes.first?.leaderName == nil)
        #expect(feed.config.home.shortcuts.count == 1)
        #expect(feed.config.home.shortcuts.first?.label.en == nil)
        #expect(feed.config.update == nil)
        #expect(feed.config.maintenance.message == nil)
        #expect(feed.config.texts.privacyUrl == nil)
    }

    @Test func homeMineResponsesMap() throws {
        let full = try response("HomeMine.full", as: HomeMineDTO.self).toDomain()
        #expect(full.registrations.count == 1)
        #expect(full.registrations[0].tickets.count == 1)
        #expect(full.me.email != nil)

        let minimal = try response("HomeMine.minimal", as: HomeMineDTO.self).toDomain()
        #expect(minimal.registrations.count == 1)
        #expect(minimal.registrations.first?.event.title.en == nil)
        #expect(minimal.registrations.first?.tickets.first?.sessionStartsAt == nil)
        #expect(minimal.me.email == nil)
        #expect(minimal.nextRegistration == nil)
    }

    @Test func aRegistrationCancelledWithItsSessionIsNotTheNextEvent() throws {
        // Respuesta real (paso 9b): la iglesia canceló la función de Bruno; su registro queda cancelado, con el boleto
        // anulado. Inicio no lo muestra como su próximo evento (ni ofrece boletos ni pagar).
        let mine = try response("Real/HomeMine.funcion-cancelada", as: HomeMineDTO.self).toDomain()
        #expect(mine.registrations.map(\.status) == [.cancelled])
        #expect(mine.registrations.first?.event.cancelled == false)
        #expect(mine.registrations.first?.sessionCancelled == true)
        #expect(mine.nextRegistration == nil)
    }

    @Test func beforeTheSweepACancelledSessionIsNotTheNextEventEither() throws {
        // Respuesta real (paso 9c), antes de que el servicio de trabajos cancele los registros: el apartado de Ana en
        // el concierto cancelado y el de la obra cuya función se canceló siguen pendientes. El de la obra ya dice
        // `sessionCancelled`: Inicio tampoco lo toma (antes lo mostraba con «paga antes del…»).
        let mine = try response("Real/HomeMine.funcion-cancelada-antes-del-barrido", as: HomeMineDTO.self).toDomain()
        #expect(mine.registrations.map(\.status) == [.pendingPayment, .pendingPayment])
        #expect(mine.registrations.map(\.event.cancelled) == [true, false])
        #expect(mine.registrations.map(\.sessionCancelled) == [false, true])
        #expect(mine.nextRegistration == nil)
    }
}

// Pasaron de AmistadAPITests: ahora Inicio decodifica a su DTO y lo convierte en entidades.
final class DecodingTests: XCTestCase {
    func testHomeFeedDecodes() throws {
        let dto = try GraphQLClient.decode(HomeDTO.self, from: Data(Fixtures.home.utf8), status: 200)
        let feed = dto.toDomain()

        XCTAssertFalse(feed.live.isLive)
        XCTAssertEqual(feed.live.nextGathering?.eventId, "ev_1")
        XCTAssertEqual(feed.live.nextGathering?.startsAt, APIDate.parse("2026-12-13T17:00:00Z"))

        XCTAssertNil(feed.announcements.unreadCount)
        XCTAssertEqual(feed.announcements.nodes.first?.title.es, "Cambio de horario")
        XCTAssertNil(feed.announcements.nodes.first?.read)

        XCTAssertEqual(feed.messages.nodes.first?.kind, .message)
        XCTAssertEqual(feed.messages.nodes.first?.durationSeconds, 2520)
        XCTAssertEqual(feed.seriesList.nodes.first?.itemCount, 6)

        let event = try XCTUnwrap(feed.events.nodes.first)
        XCTAssertEqual(event.startsOn, CalendarDay(year: 2026, month: 12, day: 13))
        XCTAssertEqual(event.status, .published)
        XCTAssertEqual(event.type, .unknown, "Un tipo que esta versión no conoce no rompe la lista")
        XCTAssertTrue(event.isGeneralMeeting)
        XCTAssertEqual(event.location?.mapsUrl, "https://maps.example.org/amistad")

        XCTAssertEqual(feed.groups.nodes.first?.type, .smallGroup)
        XCTAssertEqual(feed.config.home.shortcuts.map(\.link), ["https://somosamistad.org/dar"])
        XCTAssertEqual(feed.config.update?.required, false)
    }

    func testHomeMinePicksTheNextConfirmedOrHeldRegistration() throws {
        let json = #"""
        {"data":{"me":{"personId":"p1","name":"Ana Lucía Torres","email":null,"phone":null},
        "registrations":[
          {"id":"rc","status":"pending_payment","balanceDue":5000,"payBy":null,"sessionCancelled":false,"event":{"id":"ec","startsOn":"2026-12-09","endsOn":"2026-12-09","cancelled":true,"title":{"es":"Cancelado","en":null}},"tickets":[]},
          {"id":"rx","status":"expired","balanceDue":0,"payBy":null,"sessionCancelled":false,"event":{"id":"ex","startsOn":"2026-12-09","endsOn":"2026-12-09","cancelled":false,"title":{"es":"Vencido","en":null}},"tickets":[]},
          {"id":"rs","status":"pending_payment","balanceDue":5000,"payBy":null,"sessionCancelled":true,"event":{"id":"es","startsOn":"2026-12-09","endsOn":"2026-12-09","cancelled":false,"title":{"es":"Función cancelada","en":null}},"tickets":[]},
          {"id":"r0","status":"pending_payment","balanceDue":5000,"payBy":"2026-12-08T18:00:00-06:00","sessionCancelled":false,"event":{"id":"e0","startsOn":"2026-12-10","endsOn":"2026-12-10","cancelled":false,"title":{"es":"Cena","en":null}},"tickets":[]},
          {"id":"r1","status":"confirmed","balanceDue":0,"sessionCancelled":false,"event":{"id":"e1","startsOn":"2026-12-12","endsOn":"2026-12-12","cancelled":false,"title":{"es":"Noche de adoración","en":null}},
           "tickets":[{"id":"t1","kind":"ticket","status":"active","code":"AMS1.k.r.s","sessionStartsAt":"2026-12-12T19:00:00-06:00"},{"id":"t2","kind":"pass","status":"void","code":"AMS1.k.r.x","sessionStartsAt":null}]}
        ]}}
        """#
        let mine = try GraphQLClient.decode(HomeMineDTO.self, from: Data(json.utf8), status: 200).toDomain()
        XCTAssertEqual(mine.me.firstName, "Ana")
        // Un apartado cuenta (con su fecha para pagar); un evento cancelado, una función cancelada o un registro vencido, no.
        XCTAssertEqual(mine.nextRegistration?.id, "r0")
        XCTAssertEqual(mine.nextRegistration?.payBy, APIDate.parse("2026-12-09T00:00:00Z"))
        let confirmed = HomeMine(me: mine.me, registrations: mine.registrations.filter { $0.status == .confirmed })
        XCTAssertEqual(confirmed.nextRegistration?.id, "r1")
        XCTAssertEqual(confirmed.nextRegistration?.activeTickets.map(\.id), ["t1"])
    }
}
