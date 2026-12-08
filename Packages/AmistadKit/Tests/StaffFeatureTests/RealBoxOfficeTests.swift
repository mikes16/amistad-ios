@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Las respuestas reales de taquilla, totales y equipo (`Responses/Real/StaffBoxOffice*`, `StaffRecordPayment.*`,
/// `StaffTotals.*`, `StaffPermissions.*`, `StaffSetPermissions.*`): la API levantada contra una base limpia, en cada
/// caso de la revisión del PR #12 (cotizar, vender con y sin llave repetida, cada rechazo, cobrar todo o una parte,
/// cada motivo de un pago no aceptado, los totales por función y por día, el equipo y fijar permisos con cada error).
/// Todas pasan por el repositorio real (`GraphQLStaffRepository`), con el estado HTTP con que llegaron.
@Suite("Servidores: respuestas reales de taquilla, totales y equipo")
struct RealBoxOfficeTests {
    static let quotes = [
        "quote", "quote-esperado-igual", "PriceChanged", "PartyTooLarge", "AlreadyRegistered", "PaymentMethodNotAllowed",
        "EventNotOpen", "EventFull", "EventFull-cotizar-uno", "sin-costo", "solo-efectivo", "funcion", "sin-funcion",
        "nombre-vacio", "celular-malo", "fecha-mala", "repetida", "sin-permiso", "fuera-de-alcance", "dia-alcanza-funcion",
        "dia-de-manana-sin-funciones", "sin-sesion",
    ]
    static let sales = [
        "efectivo", "efectivo-misma-llave", "misma-llave-otros-datos", "sin-celular", "otra-llave-mismos-datos",
        "otra-llave-con-celular", "terminal", "folio-repetido", "terminal-sin-folio", "PriceChanged", "PartyTooLarge",
        "AlreadyRegistered", "PaymentMethodNotAllowed", "EventNotOpen", "sin-costo", "funcion", "pase-por-persona", "sin-llave",
        "sin-permiso", "fuera-de-alcance", "llena-el-cupo", "EventFull",
    ]
    static let payments = [
        "parcial-aceptado", "parcial-misma-llave", "parcial-otra-llave", "amount_too_large", "completo", "nothing_due",
        "not_payable", "partial_not_allowed", "completo-con-limite-vencido", "no_room", "terminal", "folio-repetido",
        "folio-de-una-venta", "monto-cero", "monto-negativo", "monto-enorme", "tarjeta", "sin-llave", "sin-permiso",
        "solo-entrada", "otro-evento", "fuera-de-alcance", "dia-alcanza-funcion", "en-su-funcion",
    ]
    static let totals = ["sin-funciones", "por-funcion", "por-funcion-alcance", "por-dia", "por-dia-alcance", "gratis", "sin-permiso", "solo-entrada"]
    static let teams = ["todo-el-evento", "de-una-funcion", "de-un-dia", "sin-permiso"]
    static let sets = [
        "a-mi-mismo", "coordinacion", "sin-vencimiento", "vence-despues", "vencimiento-pasado", "repetido", "agregar-taquilla",
        "lo-mismo-otra-vez", "quitar-uno-que-dio-el-panel", "alguien-sin-permisos", "persona-que-no-existe", "vaciar",
        "funcion-fuera-de-alcance", "todo-el-evento-fuera-de-alcance", "dia-fuera-de-alcance", "solo-mi-funcion", "de-un-dia-da-funcion",
    ]
    /// Las que no llegaron con HTTP 200.
    static let statuses = ["StaffBoxOfficeQuote.fecha-mala": 400]

    /// Los clientes de prueba se quedan vivos toda la corrida: la red de prueba los busca por su dirección y no los
    /// retiene.
    private static let alive = Alive()

    final class Alive: @unchecked Sendable {
        private let lock = NSLock()
        private var apis: [RecordingAPI] = []

        func keep(_ api: RecordingAPI) -> RecordingAPI {
            lock.withLock { apis.append(api) }
            return api
        }
    }

    /// El repositorio real, que contesta esa respuesta (con su estado HTTP) a cualquier petición.
    static func repository(_ name: String) throws -> GraphQLStaffRepository {
        let data = try real(name)
        let status = statuses[name] ?? 200
        return GraphQLStaffRepository(api: alive.keep(RecordingAPI(app: .servidores, respondHTTP: { _ in (status, data) })).client)
    }

    /// El repositorio real con una respuesta por operación (las que no están, `{"data":null}`).
    static func repository(answering answers: [String: String]) throws -> (GraphQLStaffRepository, RecordingAPI) {
        var bodies: [String: Data] = [:]
        for (operation, name) in answers { bodies[operation] = try real(name) }
        let fixed = bodies
        let api = alive.keep(RecordingAPI(app: .servidores) { request in fixed[request.operationName] ?? Data(#"{"data":null}"#.utf8) })
        return (GraphQLStaffRepository(api: api.client), api)
    }

    static let request = BoxOfficeRequest(eventId: "ev_1", sessionId: nil, people: [WalkIn(name: "Juan Pérez")])
    static let payment = PaymentRequest(eventId: "ev_1", registrationId: "r_1", amountCents: 100, payment: DoorPaymentInput(method: .cash, reference: nil))

    /// Lo que dijo cada respuesta, en una palabra (o el código del error). Falla si alguna no se entiende.
    private func kind(_ name: String, _ work: () async throws -> String) async -> String {
        do {
            return try await work()
        } catch let rejected as StaffRejected {
            return "rejected:" + rejected.fields.keys.sorted().joined(separator: ",")
        } catch {
            if case APIError.decoding = error { Issue.record("\(name): no se entendió: \(error)") }
            if case APIError.emptyResponse = error { Issue.record("\(name): vacía") }
            return "error:" + (AppError(error).code ?? "?")
        }
    }

    @Test func everyRealAnswerIsUnderstood() async throws {
        var seen: [String: String] = [:]
        for name in Self.quotes {
            let repository = try Self.repository("StaffBoxOfficeQuote.\(name)")
            seen["quote.\(name)"] = await kind(name) {
                switch try await repository.quote(Self.request, expectedTotalCents: nil) {
                case .quote: "quote"
                case .refused(let refusal): "refused:\(refusal)"
                }
            }
        }
        for name in Self.sales {
            let repository = try Self.repository("StaffBoxOfficeSale.\(name)")
            seen["sale.\(name)"] = await kind(name) {
                switch try await repository.sell(Self.request, expectedTotalCents: 0, payment: DoorPaymentInput(method: .cash, reference: nil), idempotencyKey: UUID()) {
                case .sold(let sale):
                    // La huella de cada código que llegó es la que queda en la lista.
                    #expect(Set(sale.tickets.map(\.codeHash)) == Set(sale.registration.tickets.map(\.codeHash)), "\(name)")
                    return "sold"
                case .refused(let refusal): return "refused:\(refusal)"
                }
            }
        }
        for name in Self.payments {
            let repository = try Self.repository("StaffRecordPayment.\(name)")
            seen["payment.\(name)"] = await kind(name) {
                switch try await repository.recordPayment(Self.payment, idempotencyKey: UUID()) {
                case .recorded: return "recorded"
                case .refused(let refusal):
                    #expect(refusal.reason != .unknown, "\(name)")
                    return "refused:\(refusal.reason.rawValue)"
                }
            }
        }
        for name in Self.totals {
            let repository = try Self.repository("StaffTotals.\(name)")
            seen["totals.\(name)"] = await kind(name) { _ = try await repository.totals(eventId: "ev_1"); return "totals" }
        }
        for name in Self.teams {
            let repository = try Self.repository("StaffPermissions.\(name)")
            seen["team.\(name)"] = await kind(name) { _ = try await repository.team(eventId: "ev_1"); return "team" }
        }
        for name in Self.sets {
            let repository = try Self.repository("StaffSetPermissions.\(name)")
            seen["set.\(name)"] = await kind(name) { _ = try await repository.setPermissions(eventId: "ev_1", personId: "p", permissions: []); return "member" }
        }
        #expect(seen.count == 97)
        #expect(seen["quote.sin-funcion"] == "rejected:input.sessionId")
        #expect(seen["quote.fecha-mala"] == "error:validation_failed", "HTTP 400, antes de correr")
        #expect(seen["quote.sin-sesion"] == "error:unauthenticated")
        #expect(seen["sale.misma-llave-otros-datos"] == "error:idempotency_conflict")
        #expect(seen["sale.folio-repetido"] == "rejected:input.payment.reference")
        #expect(seen["sale.sin-llave"] == "rejected:Idempotency-Key")
        #expect(seen["payment.folio-repetido"] == "rejected:input.reference")
        #expect(seen["payment.monto-cero"] == "rejected:input.amount")
        #expect(seen["payment.tarjeta"] == "rejected:input.method")
        #expect(seen["payment.otro-evento"] == "error:not_found")
        #expect(seen["set.a-mi-mismo"] == "error:permission_denied")
        #expect(seen["set.persona-que-no-existe"] == "rejected:input.personId")
        #expect(seen["set.funcion-fuera-de-alcance"] == "rejected:input.permissions.1.sessionId")
        #expect(seen["set.dia-fuera-de-alcance"] == "rejected:input.permissions.0.dayId")
        for reason in ["amount_too_large", "nothing_due", "not_payable", "partial_not_allowed", "no_room"] {
            #expect(seen["payment.\(reason)"] == "refused:\(reason)")
        }
        for name in ["sin-permiso", "fuera-de-alcance"] {
            #expect(seen["quote.\(name)"] == "error:permission_denied")
            #expect(seen["sale.\(name)"] == "error:permission_denied")
            #expect(seen["payment.\(name)"] == "error:permission_denied")
        }
        #expect(seen.values.filter { $0 == "sold" }.count == 11)
    }

    @Test func whatTheRealAnswersSay() async throws {
        guard case .quote(let quote) = try await Self.repository("StaffBoxOfficeQuote.quote").quote(Self.request, expectedTotalCents: nil) else {
            Issue.record("Una cotización")
            return
        }
        #expect(quote.totalCents == 60000)
        #expect(quote.lines.map(\.amountCents) == [25000, 25000, 10000])
        #expect(quote.lines.last?.priceLabel?.es == "Niños")
        #expect(quote.methods == [.cash, .terminal])
        #expect(quote.placesLeft == 28)
        guard case .quote(let free) = try await Self.repository("StaffBoxOfficeQuote.sin-costo").quote(Self.request, expectedTotalCents: nil) else {
            Issue.record("Sin costo")
            return
        }
        #expect(free.totalCents == 0)
        #expect(free.methods.isEmpty)
        #expect(free.placesLeft == nil)
        #expect(try await Self.repository("StaffBoxOfficeQuote.PriceChanged").quote(Self.request, expectedTotalCents: 1) == .refused(.priceChanged(newTotalCents: 25000)))

        let sell = { (name: String) in
            try await Self.repository("StaffBoxOfficeSale.\(name)").sell(
                Self.request, expectedTotalCents: 0, payment: DoorPaymentInput(method: .cash, reference: nil), idempotencyKey: UUID()
            )
        }
        #expect(try await sell("efectivo") == sell("efectivo-misma-llave"), "La misma llave contesta lo mismo")
        guard case .sold(let passes) = try await sell("pase-por-persona"), case .sold(let gratis) = try await sell("sin-costo") else {
            Issue.record("Vendidas")
            return
        }
        #expect(passes.tickets.map(\.kind) == [.pass, .pass])
        #expect(passes.tickets.allSatisfy { $0.attendeeId != nil })
        #expect(gratis.payment == nil)
        #expect(gratis.registration.paymentState == .free)
        guard case .refused(.alreadyRegistered(let who)) = try await sell("AlreadyRegistered") else {
            Issue.record("Ya registrado")
            return
        }
        #expect(who != nil, "El registro, pero no a quién de las personas")

        let pay = { (name: String) in try await Self.repository("StaffRecordPayment.\(name)").recordPayment(Self.payment, idempotencyKey: UUID()) }
        guard case .recorded(let partial) = try await pay("parcial-aceptado") else {
            Issue.record("Parcial")
            return
        }
        #expect(partial.status == .pendingPayment)
        #expect([partial.totalCents, partial.amountPaidCents, partial.balanceDueCents] as [Int] == [25000, 10000, 15000])
        #expect(try await pay("parcial-misma-llave") == .recorded(partial), "La misma llave contesta lo mismo")
        guard case .refused(let tooMuch) = try await pay("amount_too_large") else {
            Issue.record("Pasa del saldo")
            return
        }
        #expect(tooMuch.balanceDueCents == 5000)

        let byDay = try await Self.repository("StaffTotals.por-dia").totals(eventId: "ev_1")
        #expect(byDay.checkinMode == .perDay)
        #expect(byDay.rows.count == 2)
        let bySession = try await Self.repository("StaffTotals.por-funcion").totals(eventId: "ev_1")
        #expect(bySession.total.pendingPayment == 1)
        #expect(bySession.total.amountDueCents == 18000)
    }

    /// Cómo clasifica cada error real un cobro que salió: si dice qué pasó con un envío anterior con la misma llave.
    @Test func whatEachRealErrorSaysAboutACharge() async throws {
        func error(_ name: String) async -> any Error {
            do {
                _ = try await Self.repository(name).sell(
                    Self.request, expectedTotalCents: 0, payment: DoorPaymentInput(method: .cash, reference: nil), idempotencyKey: UUID()
                )
                return AppError(.failed)
            } catch {
                return error
            }
        }
        #expect(ChargeError.classify(await error("StaffBoxOfficeSale.folio-repetido")) == .answered)
        #expect(ChargeError.classify(await error("StaffBoxOfficeSale.sin-permiso")) == .answered)
        #expect(ChargeError.classify(await error("StaffBoxOfficeSale.misma-llave-otros-datos")) == .keyConflict)
        #expect(ChargeError.classify(await error("StaffBoxOfficeQuote.sin-sesion")) == .beforeRunning)
        #expect(ChargeError.classify(await error("StaffBoxOfficeQuote.fecha-mala")) == .answered)
    }

    // MARK: - Por las pantallas

    @MainActor
    @Test func aRealQuoteAndSaleThroughTheBoxOffice() async throws {
        let (repository, api) = try Self.repository(answering: [
            "StaffBoxOfficeQuote": "StaffBoxOfficeQuote.quote-esperado-igual",
            "StaffBoxOfficeSale": "StaffBoxOfficeSale.efectivo",
        ])
        let session = FakeStaffSession()
        let store = MemoryPendingChargeStore()
        let charges = PendingCharges(
            store: store, session: session, repository: repository,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository())
        )
        let me = profile([staffEvent("ev_1", grants: [grant(.boxOffice)])])
        let model = BoxOfficeViewModel(eventId: "ev_1", repository: repository, charges: charges, session: session, profile: { me }, isOnline: { true })
        model.people[0].name = "Juan Pérez"
        await model.requestQuote()
        #expect(model.quote?.totalCents == 25000)
        model.startCharge()
        await model.charge()
        #expect(model.step == .sold)
        #expect(model.sale?.payment?.amountCents == 35000)
        #expect(model.pending == nil)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
        let sale = try #require(api.requests.last)
        #expect(sale.headers["Idempotency-Key"] != nil)
    }

    @MainActor
    @Test func aRealSessionErrorIsShownInTheBoxOffice() async throws {
        let (repository, _) = try Self.repository(answering: ["StaffBoxOfficeQuote": "StaffBoxOfficeQuote.sin-funcion"])
        let session = FakeStaffSession()
        let me = profile([staffEvent("ev_1", grants: [grant(.boxOffice)])])
        let model = BoxOfficeViewModel(
            eventId: "ev_1", repository: repository, charges: .preview(session: session), session: session, profile: { me }, isOnline: { true }
        )
        model.people[0].name = "Juan Pérez"
        await model.requestQuote()
        #expect(model.needsSession)
        #expect(model.fieldErrors["sessionId"] == "Elige una función.")
        #expect(model.step == .people)
    }

    @MainActor
    @Test func realPaymentAnswersThroughCollectingWhatIsOwed() async throws {
        let session = FakeStaffSession()
        let me = profile([staffEvent("ev_1", grants: [grant(.boxOffice)])])
        let owing = registration("r_2", "Laura Méndez", status: .pendingPayment, payment: .pending, due: 25000)
        func model(_ answer: String) throws -> CollectPaymentViewModel {
            let (repository, _) = try Self.repository(answering: ["StaffRecordPayment": "StaffRecordPayment.\(answer)"])
            let charges = PendingCharges(
                store: MemoryPendingChargeStore(), session: session, repository: repository,
                rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository())
            )
            return CollectPaymentViewModel(eventId: "ev_1", registration: owing, charges: charges, session: session, profile: { me }, isOnline: { true })
        }
        let partial = try model("parcial-aceptado")
        partial.partial = true
        partial.amountText = "100"
        await partial.pay()
        #expect(partial.summary == "Quedan $150 por pagar. Total $250 · pagado $100.")

        let whole = try model("partial_not_allowed")
        whole.partial = true
        whole.amountText = "100"
        await whole.pay()
        #expect(whole.partialRefused)
        #expect(!whole.offersPartial)

        let zero = try model("monto-cero")
        zero.partial = true
        zero.amountText = "1"
        await zero.pay()
        #expect(zero.fieldErrors["amount"] == "El monto debe ser mayor a cero.", "Junto al monto, no «Revisa los datos marcados.»")
        #expect(zero.problem == nil)

        let folio = try model("folio-repetido")
        folio.method = .terminal
        folio.reference = "T-1"
        await folio.pay()
        #expect(folio.fieldErrors["reference"] == "Ese folio ya se registró en otro pago.")
    }

    /// El equipo real que ve una Coordinación de un día: Mario tiene Entrada en funciones que el calendario no conoce
    /// (no se trajo) y la API dice que las puedo cambiar. Se guardan tal cual.
    @MainActor
    @Test func aDayCoordinatorSavesSomeoneWithSessionsTheCalendarDoesNotKnow() async throws {
        let (repository, api) = try Self.repository(answering: [
            "StaffPermissions": "StaffPermissions.de-un-dia",
            "StaffSetPermissions": "StaffSetPermissions.de-un-dia-da-funcion",
        ])
        let team = try await repository.team(eventId: "ev_1")
        let mine = try #require(team.first { $0.isMe }?.grants.first { $0.permission == .coordination })
        let mario = try #require(team.first { $0.name == "Mario Miembro" })
        let session = FakeStaffSession()
        let me = profile([staffEvent("ev_1", grants: [
            StaffGrant(id: mine.id, permission: .coordination, dayId: mine.dayId, sessionId: nil, expiresAt: nil, grantedBy: ""),
        ])])
        let model = TeamViewModel(eventId: "ev_1", repository: repository, session: session, profile: { me }, isOnline: { true })
        await model.load()
        model.edit(mario.personId)
        let editor = try #require(model.editing)
        #expect(editor.drafts.map(\.permission) == [.checkin, .checkin, .boxOffice])
        #expect(editor.readOnly.map(\.permission) == [.totals])
        await editor.save()
        #expect(editor.drafts.allSatisfy { $0.error == nil })
        let sent = try #require(api.requests.last)
        #expect(sent.operationName == "StaffSetPermissions")
        guard case .object(let input)? = sent.variables["input"], case .array(let permissions)? = input["permissions"] else {
            Issue.record("Sin permisos")
            return
        }
        #expect(permissions.count == 3)
    }
}
