@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Una respuesta real del backend (`Responses/Real/`): la API levantada contra Postgres con datos de prueba
/// inventados, pedida con el texto exacto de las operaciones del manifiesto. Vigilan que lo que de verdad manda la
/// API se siga entendiendo.
func real(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses/Real")))
}

private func decodeReal<Response: Decodable>(_ name: String, as type: Response.Type) throws -> Response {
    try GraphQLClient.decode(Response.self, from: real(name), status: 200)
}

private func instant(_ text: String) -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: text) ?? .distantPast
}

@Suite("Servidores: respuestas reales del backend")
struct RealResponsesTests {
    @Test func myPermissionsWithoutAccess() throws {
        let profile = try decodeReal("StaffMe.sin-acceso", as: StaffMeResponse.self).toDomain()
        #expect(profile.events.isEmpty)
        #expect(profile.accessRequests.isEmpty)
        #expect(profile.ticketKeys.count == 1)
        #expect(profile.ticketKeys.first?.isCurrent == true)
        #expect(profile.name == "Sara Servidora")
        #expect(!profile.hasAccess(at: instant("2026-12-08T07:04:33Z")))
    }

    @Test func myPermissionsWithARequest() throws {
        let profile = try decodeReal("StaffMe.con-solicitud", as: StaffMeResponse.self).toDomain()
        #expect(profile.events.isEmpty)
        let request = try #require(profile.accessRequests.first)
        #expect(request.status == .pending)
        #expect(request.permission == .checkin)
        #expect(request.eventId == "01a25469-7ea7-7382-86d3-b7a4d431ba5e")
        #expect(request.createdAt == instant("2026-12-08T07:04:33Z"), "La API manda la zona -06:00")
        #expect(request.decidedAt == nil)
    }

    @Test func myPermissionsWithGrants() throws {
        let profile = try decodeReal("StaffMe.con-permisos", as: StaffMeResponse.self).toDomain()
        let event = try #require(profile.events.first)
        #expect(event.grants.count == 2)
        let box = try #require(event.grants.first { $0.permission == .boxOffice })
        #expect(box.expiresAt == instant("2026-12-09T07:04:33Z"), "Vencimiento con zona -06:00")
        #expect(box.isEventWide)
        let checkin = try #require(event.grants.first { $0.permission == .checkin })
        #expect(checkin.expiresAt == nil)
        let after = instant("2026-12-09T07:04:34Z")
        #expect(event.permissions(at: instant("2026-12-09T07:04:32Z")) == [.checkin, .boxOffice])
        #expect(event.permissions(at: after) == [.checkin])
        #expect(profile.checkinScopes(at: after) == [event.id: "event"])
        // Dar el permiso desde el panel no cambia la solicitud: sigue pendiente junto al permiso.
        #expect(profile.accessRequests.first?.status == .pending)
    }

    @Test func eventsOfADate() throws {
        for name in ["StaffAssignments.hoy", "StaffAssignments.sin-fecha"] {
            let item = try #require(try decodeReal(name, as: StaffAssignmentsResponse.self).toDomain().first)
            #expect(item.ticketing == .perRegistration)
            #expect(item.checkinMode == .singleUse)
            #expect(item.points == ["Puerta 1"])
            #expect(item.days.first?.date == CalendarDay(year: 2026, month: 12, day: 8))
            #expect(item.sessions.first?.startsAt == instant("2026-12-09T02:00:00Z"))
            #expect(item.grants.count == 2)
            #expect(!item.cancelled)
        }
        #expect(try decodeReal("StaffAssignments.sin-acceso", as: StaffAssignmentsResponse.self).toDomain().isEmpty)
    }

    @Test func askingForAccessTwiceGivesTheSameRequest() throws {
        let first = try decodeReal("StaffRequestAccess", as: StaffRequestAccessResponse.self).staffRequestAccess.toDomain()
        let again = try decodeReal("StaffRequestAccess.repetida", as: StaffRequestAccessResponse.self).staffRequestAccess.toDomain()
        #expect(first == again)
        #expect(first.status == .pending)
        #expect(first.permission == .checkin)
    }

    @Test func theListByPages() throws {
        for name in ["StaffRoster.completa", "StaffRoster.pagina-1"] {
            let page = try decodeReal(name, as: StaffRosterResponse.self).toDomain()
            #expect(page.serverTime == instant("2026-12-08T07:03:33Z"))
            #expect(!page.hasNextPage)
            let registration = try #require(page.registrations.first)
            #expect(registration.status == .confirmed)
            #expect(registration.paymentState == .free)
            #expect(registration.phoneLast4 == "4567")
            #expect(registration.attendees.count == 2)
            #expect(registration.tickets.first?.kind == .ticket)
            #expect(registration.checkins.count == 2)
            #expect(registration.checkins.first?.scannedBy == "Saúl Servidor")
        }
        for name in ["StaffRoster.pagina-2", "StaffRoster.desde-serverTime"] {
            let page = try decodeReal(name, as: StaffRosterResponse.self).toDomain()
            #expect(page.registrations.isEmpty)
            #expect(page.endCursor == nil)
            #expect(!page.hasNextPage)
        }
    }

    @Test func search() throws {
        for name in ["StaffSearch.nombre", "StaffSearch.celular"] {
            let found = try decodeReal(name, as: StaffSearchResponse.self).staffSearch.map { $0.toDomain() }
            #expect(found.map(\.contactName) == ["Ana Prueba"])
        }
        #expect(try decodeReal("StaffSearch.vacia", as: StaffSearchResponse.self).staffSearch.isEmpty)
    }

    @Test func errors() async throws {
        do {
            _ = try decodeReal("StaffRoster.sin-permiso", as: StaffRosterResponse.self)
            Issue.record("Debía fallar")
        } catch {
            #expect(AppError(error).code == "permission_denied")
        }
        // Lo que dice la pantalla: el motivo de la API.
        let api = RecordingAPI(responding: try real("StaffSearch.muy-corta"))
        do {
            _ = try await StaffFeature.liveRepository(api: api.client).search(eventId: "ev", query: "a")
            Issue.record("Debía fallar")
        } catch {
            #expect((error as? StaffRejected)?.message == "Escribe al menos 2 letras.")
        }
    }

    /// La respuesta real completa, por todo el camino: repositorio → `OfflineRosters` → archivo → búsqueda.
    @MainActor
    @Test func theRealListGoesThroughSyncFileAndSearch() async throws {
        let eventId = "01a25469-7ea7-7382-86d3-b7a4d431ba5e"
        let api = RecordingAPI(responding: try real("StaffRoster.completa"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = FakeStaffSession()
        let rosters = OfflineRosters(
            store: StaffFeature.rosterStore(directory: directory), session: session,
            repository: StaffFeature.liveRepository(api: api.client)
        )
        let result = await rosters.sync(eventId: eventId, scope: "event", keys: [])
        #expect(result.status == .synced)
        #expect(result.roster?.since == instant("2026-12-08T07:03:33Z"))

        // Lo que se lee del archivo (con otra instancia, sin la copia en memoria) es idéntico a lo que se bajó.
        let fresh = OfflineRosters(store: StaffFeature.rosterStore(directory: directory), session: session, repository: FakeStaffRepository())
        let saved = await fresh.saved(eventId: eventId, scope: "event")
        #expect(saved == result.roster)

        // La segunda vez pide con `since` = el `serverTime` real.
        _ = await rosters.sync(eventId: eventId, scope: "event", keys: [])
        #expect(api.requests.last?.variables["since"] == .string("2026-12-08T07:03:33.000Z"))
        let index = RosterIndex(saved?.registrations ?? [])
        if case .success(let query)? = RosterQuery.parse("beto") { #expect(index.search(query).count == 1) }
        if case .success(let query)? = RosterQuery.parse("4567") { #expect(index.search(query).count == 1) }
    }
}

/// Las respuestas reales de lo que cambió en la API para el 9a: el backend local con un congreso de dos días (entrada
/// por día), una servidora con Entrada solo mañana y otra con Entrada en todo el evento.
@Suite("Servidores: respuestas reales del paso 9a")
struct RealResponses9aTests {
    private func batch(_ name: String) throws -> CheckinBatch {
        try decodeReal("StaffSubmitCheckins.\(name)", as: StaffSubmitCheckinsResponse.self).toDomain()
    }

    @Test func aScanMyPermissionDidNotCoverIsHeldWithItsReason() throws {
        let answer = try batch("fuera-de-alcance")
        let outcome = try #require(answer.outcomes.first)
        #expect(outcome.result == .outOfScope)
        #expect(outcome.checkinId == nil)
        let held = try #require(CheckinOutcome.hold(for: answer.outcomes))
        #expect(held.0 == .outOfScope)
        #expect(held.1 == "Tu permiso de Entrada no cubre esta función o día, ni lo cubría a la hora del escaneo. No se registró.")
        #expect(answer.serverTime == instant("2026-12-09T11:36:41Z"))
    }

    @Test func aScanWithInvalidDataIsHeldAndTheRestGoOn() throws {
        let answer = try batch("datos-invalidos-por-escaneo")
        let outcome = try #require(answer.outcomes.first)
        #expect(outcome.result == .invalid)
        #expect(outcome.attendeeId == nil)
        #expect(CheckinOutcome.hold(for: answer.outcomes)?.0 == .rejected)
        #expect(CheckinOutcome.hold(for: answer.outcomes)?.1.hasPrefix("Escaneo inválido (punto)") == true)
    }

    @Test func anAcceptedScanSaysWhereItWasSavedAndTheServerTime() throws {
        let answer = try batch("dia-de-la-entrada")
        let outcome = try #require(answer.outcomes.first)
        #expect(outcome.result == .accepted)
        #expect(outcome.sessionId == nil)
        #expect(outcome.dayId == "01a25a97-66b2-726d-a0d1-8dfdcc866bdf")
        #expect(answer.serverTime == instant("2026-12-09T11:36:41Z"))
        #expect(CheckinOutcome.hold(for: answer.outcomes) == nil)
    }

    @Test func staffMeBringsTheServerTime() throws {
        let profile = try decodeReal("StaffMe.con-hora-del-servidor", as: StaffMeResponse.self).toDomain()
        #expect(profile.serverTime == instant("2026-12-09T11:36:41Z"))
        #expect(profile.events.first?.grants.first?.permission == .checkin)
    }

    @Test func theListBringsTheModeOfEachEntryAndHowManyThereAre() throws {
        let page = try decodeReal("StaffRoster.con-modo-y-total", as: StaffRosterResponse.self).toDomain()
        #expect(page.totalCount == 2)
        #expect(page.hasNextPage)
        let checkin = try #require(page.registrations.first?.checkins.first)
        #expect(checkin.mode == .perDay)
        #expect(checkin.dayId == "01a25a97-66b2-726d-a0d1-8dfdcc866bdf")
    }

    @Test func searchingWithFewerThanFourDigitsSaysSo() async throws {
        let api = RecordingAPI(responding: try real("StaffSearch.tres-digitos"))
        do {
            _ = try await StaffFeature.liveRepository(api: api.client).search(eventId: "ev", query: "123")
            Issue.record("Debía fallar")
        } catch {
            #expect((error as? StaffRejected)?.message == "Escribe al menos 4 dígitos del celular.")
        }
    }
}
