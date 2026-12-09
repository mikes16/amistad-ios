@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Las respuestas reales de `staffSubmitCheckins` (`Responses/Real/StaffSubmitCheckins.*.json`): la API levantada
/// contra una base limpia, con la llave de desarrollo, en cada caso de la revisión del PR #11 (aceptadas, ya entró,
/// firma falsa, otro evento, cancelado, a mano, dos teléfonos, reloj adelantado, respuesta perdida, sin permiso, otra
/// función, reingreso, pase por día, falta pagar, datos inválidos).
@Suite("Servidores: respuestas reales de subir entradas")
struct RealCheckinsTests {
    static let names = [
        "aceptadas", "ya-entraron", "firma-falsa", "firmado-no-emitido", "llave-desconocida", "otro-evento", "cancelado",
        "cancelado-a-mano", "tres-personas-entran-dos", "tres-personas-la-tercera", "a-mano", "a-mano-con-entrada-reciente",
        "dos-telefonos-w-primero", "dos-telefonos-w-mas-temprano", "dos-telefonos-y-primero", "dos-telefonos-y-pierde",
        "reloj-adelantado", "respuesta-perdida", "respuesta-perdida-reintento", "sin-permiso", "otra-funcion", "en-su-funcion",
        "reingreso", "permiso-de-una-funcion-otra", "permiso-de-una-funcion", "pase-por-dia", "pase-por-dia-otro",
        "pase-por-dia-otra-vez", "reloj-un-dia-adelantado", "falta-pagar", "datos-invalidos",
    ]

    private func decode(_ name: String) throws -> [CheckinOutcome] {
        try GraphQLClient.decode(StaffSubmitCheckinsResponse.self, from: real("StaffSubmitCheckins.\(name)"), status: 200).toDomain().outcomes
    }

    @Test func everyRealAnswerIsUnderstood() throws {
        var seen: Set<String> = []
        for name in Self.names {
            do {
                let outcomes = try decode(name)
                #expect(!outcomes.isEmpty, "\(name)")
                for outcome in outcomes {
                    #expect(outcome.result != .other, "\(name): un resultado que la app no conoce")
                    #expect(outcome.clientId == outcome.clientId.lowercased())
                    var key = outcome.result.rawValue
                    if outcome.replacedLaterScan { key += "+replacedLaterScan" }
                    if outcome.scannedAtAdjusted { key += "+scannedAtAdjusted" }
                    seen.insert(key)
                    switch outcome.result {
                    case .duplicate, .reentry:
                        #expect(outcome.firstScannedAt != nil && outcome.firstScannedBy != nil && outcome.checkinId != nil, "\(name)")
                    case .accepted:
                        #expect(outcome.checkinId != nil && outcome.attendeeId != nil, "\(name)")
                    default:
                        break
                    }
                }
            } catch {
                let code = AppError(error).code ?? "?"
                seen.insert("error:\(code)")
                #expect(["permission_denied", "validation_failed"].contains(code), "\(name): \(error)")
            }
        }
        for needed in [
            "accepted", "duplicate", "reentry", "unknown", "void", "wrong_session", "payment_pending",
            "accepted+replacedLaterScan", "accepted+scannedAtAdjusted", "error:permission_denied", "error:validation_failed",
        ] {
            #expect(seen.contains(needed), "Falta una respuesta real de \(needed)")
        }
    }

    @Test func whatTheRealAnswersSay() throws {
        #expect(try decode("aceptadas").map(\.result) == [.accepted, .accepted])
        let duplicate = try #require(try decode("ya-entraron").first)
        #expect(duplicate.firstScannedBy == "Saúl Servidor")
        #expect(duplicate.message == "Ya entró a las 05:41 (escaneó Saúl Servidor).")
        #expect(try decode("firma-falsa").first?.attendeeId == nil, "Un código que no llega a nadie")
        #expect(try decode("otro-evento").first?.message == "El boleto es de otro evento.")
        #expect(try decode("cancelado").first?.message == "Registro cancelado.")
        #expect(try decode("dos-telefonos-w-mas-temprano").first?.replacedLaterScan == true)
        #expect(try decode("reloj-un-dia-adelantado").first?.scannedAtAdjusted == true)
        #expect(try decode("reingreso").first?.result == .reentry)
        #expect(try decode("falta-pagar").first?.message == "Pago pendiente: faltan $250.00.")
        #expect(try decode("respuesta-perdida") == decode("respuesta-perdida-reintento"), "La misma llave contesta lo mismo")
    }

    /// Las respuestas reales de error, por todo el camino: repositorio → cola.
    @MainActor
    @Test func aRealRefusalIsHeldAndRealInvalidDataIsSentOneByOne() async throws {
        let session = FakeStaffSession()
        let denied = RecordingAPI(responding: try real("StaffSubmitCheckins.sin-permiso"))
        let queue = ScanQueue(
            store: MemoryScanStore(), session: session, repository: StaffFeature.liveRepository(api: denied.client), rosters: nil,
            deviceId: nil
        )
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        #expect(await queue.scans(eventId: "ev_1").first?.answer == .held(.permission, ScanQueue.permissionHeld))

        let invalid = RecordingAPI(responding: try real("StaffSubmitCheckins.datos-invalidos"))
        let other = ScanQueue(
            store: MemoryScanStore(), session: session, repository: StaffFeature.liveRepository(api: invalid.client), rosters: nil,
            deviceId: nil
        )
        #expect(await other.record(doorScan(1)))
        #expect(await other.record(doorScan(2)))
        #expect(await other.upload(eventId: "ev_1") == .done)
        #expect(invalid.requests.count == 3, "El lote, y luego cada una sola")
        #expect(await other.scans(eventId: "ev_1").map(\.answer) == [.held(.rejected, "Id inválido."), .held(.rejected, "Id inválido.")])
    }
}
