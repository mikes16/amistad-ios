@testable import AmistadAPI
import AmistadCore
import Foundation
import Testing
@testable import RegistrationFeature

/// Lo que la API estrenó con su paso de cuenta y con «por qué se canceló», con respuestas reales del backend local (API
/// `main`, en `Responses/Real/`): un registro de $1,000 con $400 pagados en la puerta, un boleto compartido que ya es mío,
/// la lista de espera sin familia, un registro cancelado por la persona y otro por el panel, y lo que cancela la iglesia
/// antes del barrido del servicio de trabajos.
@MainActor
@Suite("Registro: lo que estrenó la API (respuestas reales del paso 9c)")
struct AccountStepRealTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    /// El 9 de diciembre, cuando se pidieron (el plazo para pagar la cena es el 12).
    private let now = Sample.date("2026-12-09T19:00:00Z")

    private func real<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
        try response("Real/\(name)", as: type)
    }

    private func registration(_ name: String) throws -> RegistrationDetails {
        try real(name, as: RegistrationResponse.self).registration.toDomain()
    }

    private func detail(_ repository: Answers, sheet: PreviewCardSheet = PreviewCardSheet()) -> RegistrationDetailViewModel {
        RegistrationDetailViewModel(
            id: repository.id, repository: repository, session: session, changes: changes,
            checkout: CardCheckout(
                registrations: repository, sheet: sheet, session: session,
                submitted: SubmittedCardPayments(), sleep: { _ in }, now: { [now] in now }
            ),
            now: { [now] in now }
        )
    }

    // MARK: - 2. Lo que se debe (`PriceChanged.newBalanceDue`)

    @Test func aPaymentAtTheDoorIsWhatIsOwedNowAndTheSecondTryChargesIt() async throws {
        // Ana apartó la cena ($1,000) y vio su registro; Tere cobró $400 en la puerta. La app pide pagar $1,000: la API
        // no cobra y contesta lo que se debe ($600). Antes la app restaba del total lo pagado que tenía ($0), volvía a
        // pedir $1,000 y la API contestaba lo mismo, para siempre.
        let before = try registration("Registration.antes-del-pago-en-puerta")
        let atTheDoor = try registration("Registration.pago-en-puerta")
        #expect(before.balanceDue == 100000 && atTheDoor.amountPaid == 40000 && atTheDoor.balanceDue == 60000)
        let changed = try real("PayRegistration.lo-que-debes-cambio", as: PayRegistrationResponse.self).payRegistration.toDomain()
        #expect(changed == .priceChanged(newTotal: 100000, newBalanceDue: 60000))
        guard case .registration(let opened) = try real("PayRegistration.con-lo-que-se-debe", as: PayRegistrationResponse.self).payRegistration.toDomain() else {
            Issue.record("Con lo que se debe, la API abre el pago")
            return
        }
        #expect(opened.payment?.amount == 60000)

        let repository = Answers(details: [before, atTheDoor], pays: [changed, .registration(opened)])
        let model = detail(repository)
        await model.load()
        #expect(model.payTitle(at: now) == "Pagar $1,000 con tarjeta")

        await model.payByCard()
        #expect(model.dialog == .notice(title: "Lo que debes cambió", message: "Ahora falta pagar $600. Revisa y paga de nuevo."))
        #expect(model.state.value?.paid == "$400", "Se volvió a leer el registro: lo pagado en la puerta")
        #expect(model.payTitle(at: now) == "Pagar $600 con tarjeta")

        await model.payByCard()
        #expect(await repository.payRequests == [100000, 60000], "El segundo intento manda lo que se debe")
    }

    // MARK: - 8. Por qué se canceló

    @Test func whoCancelledIsSaid() throws {
        let byPerson = try registration("Registration.cancelado-por-la-persona")
        #expect(byPerson.cancellationReason == .user)
        #expect(RegistrationContent(byPerson, now: now).statusNote == "Cancelaste este registro (tú o alguien de tu familia) y sus lugares quedaron libres.")

        let cancelled = try real("CancelRegistration.la-persona", as: CancelRegistrationResponse.self).cancelRegistration.toDomain()
        guard case .cancelled(_, let fromCancel) = cancelled else {
            Issue.record("Debía ser la cancelación")
            return
        }
        #expect(fromCancel.cancellationReason == .user, "La respuesta de cancelar ya lo dice")

        let byPanel = try registration("Registration.cancelado-por-el-panel")
        #expect(byPanel.cancellationReason == .admin)
        #expect(RegistrationContent(byPanel, now: now).statusNote == "La iglesia canceló este registro y sus lugares quedaron libres.")
    }

    @Test func withoutAReasonOrWithAnUnknownOneTheGeneralTextStays() throws {
        let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Registration.cancelado-por-el-panel", withExtension: "json", subdirectory: "Responses/Real")))
        let text = String(decoding: data, as: UTF8.self)
        let general = "Este registro se canceló y sus lugares quedaron libres. Si fue porque la iglesia canceló la función, lo que pagaste se te devuelve completo."
        for replacement in ["\"cancellationReason\": null", "\"cancellationReason\": \"algo_nuevo\""] {
            let changed = text.replacingOccurrences(of: "\"cancellationReason\": \"admin\"", with: replacement)
            #expect(changed != text)
            let details = try GraphQLClient.decode(RegistrationResponse.self, from: Data(changed.utf8), status: 200).registration.toDomain()
            #expect(RegistrationContent(details, now: now).statusNote == general, "\(replacement)")
        }
    }

    @Test func payingWhatIsAlreadyCancelledSaysWhatTheAPISaysWithoutReadingItAgain() async throws {
        // La API ya no dice «Venció el apartado» de un registro cancelado: lo dice como es. Sin el rodeo del 9b (volver
        // a leer el registro para decir otra cosa), se muestra su `message`.
        let refusal = try real("PayRegistration.ya-cancelado", as: PayRegistrationResponse.self).payRegistration.toDomain()
        #expect(refusal == .holdExpired(message: "Este registro se canceló: ya no se paga."))
        let stale = try registration("Registration.antes-del-pago-en-puerta")
        let repository = Answers(details: [stale], pays: [refusal])
        let model = detail(repository)
        await model.load()

        await model.payByCard()

        #expect(model.dialog == .notice(title: "Ya no se puede pagar", message: "Este registro se canceló: ya no se paga."))
        #expect(await repository.reads == 1, "Solo la carga: el registro vuelve a cargar por `changes`, no por un rodeo")
        #expect(changes.version == 1)
        #expect(model.payTitle(at: now) == nil)
    }

    @Test func myEventsSaysTheSessionWasCancelledBeforeTheSweep() throws {
        let list = try real("MyRegistrations.funcion-cancelada-antes-del-barrido", as: MyRegistrationsResponse.self).registrations.map { $0.toDomain() }
        #expect(list.map(\.status) == [.pendingPayment, .pendingPayment], "El servicio de trabajos todavía no los cancela")
        let rows = list.map { MyEventRow($0, now: now) }
        #expect(rows.map(\.badge?.text) == ["Evento cancelado", "Función cancelada"])
        #expect(rows.map(\.detail) == [nil, nil], "Sin «Falta pagar»")
    }

    @Test func aTicketOfACancelledSessionSaysSoAndOffersNeitherWalletNorSharing() async throws {
        // El boleto de Bruno (pagado, ya entró) antes del barrido: la API todavía no lo anula; su registro ya dice que la
        // función se canceló.
        let ticket = try real("Ticket.funcion-cancelada-antes-del-barrido", as: TicketResponse.self).ticket.toDomain()
        #expect(ticket.status == .active)
        let paid = try registration("Registration.funcion-cancelada-pagado-antes-del-barrido")
        #expect(paid.id == ticket.registrationId && paid.sessionCancelled)
        let tickets = FakeTicketsRepository(tickets: [ticket])
        let model = TicketViewModel(
            ticket: ticket, repository: tickets, passes: tickets,
            offline: OfflineTickets(store: MemoryTicketStore(), session: session), session: session,
            isWalletEnabled: { true }, registrations: Answers(details: [paid]), now: { [now] in now }
        )
        #expect(model.showsWallet, "Antes de preguntar, lo que se tenía")

        await model.refresh()

        #expect(model.sessionCancelled)
        #expect(model.content.validity == .sessionCancelled)
        #expect(!model.showsWallet)
        #expect(!model.canShare)
    }

    // MARK: - 3. Un boleto compartido que ya es mío (`SharedTicket.mine`)

    @Test func theAPISaysWhenASharedTicketIsMine() throws {
        func shared(_ name: String) throws -> SharedTicket {
            try real("SharedTicket.\(name)", as: SharedTicketResponse.self).sharedTicket.toDomain()
        }
        #expect(try shared("mio-de-mi-familia").mine, "Lo compartió Beto: es de su familia")
        #expect(try !shared("mio-de-mi-familia").claimed)
        #expect(try !shared("sin-sesion").mine, "Sin sesión, nunca")
        #expect(try !shared("de-otro").mine)
        #expect(try shared("guardado-por-mi").mine && shared("guardado-por-mi").claimed, "Carla lo guardó")
        #expect(try shared("mio-ya-guardado-por-otra").mine && shared("mio-ya-guardado-por-otra").claimed, "Sigue siendo de Beto")
        // Guardar uno que ya es mío no gasta el enlace (y contesta el boleto).
        _ = try real("ClaimSharedTicket.mio-no-lo-gasta", as: ClaimSharedTicketResponse.self).claimSharedTicket.toDomain()
    }

    @Test func myOwnLinkAlreadySavedByAnotherIsStillMine() async throws {
        let ticket = try real("SharedTicket.mio-ya-guardado-por-otra", as: SharedTicketResponse.self).sharedTicket.toDomain()
        let repository = FakeTicketsRepository(tickets: [], shared: ["tok": ticket])
        let model = SharedTicketViewModel(
            token: "tok", repository: repository, offline: OfflineTickets(store: MemoryTicketStore(), session: session),
            session: session, changes: changes, now: { [now] in now }
        )
        await model.load()
        #expect(model.standing == .mine, "No «ya se guardó en otra cuenta»")
        #expect(model.standingText == "Este boleto ya es tuyo: está en tus boletos.")
        #expect(!model.canSave)
    }

    // MARK: - 4. La lista de espera sin familia

    @Test func joiningTheWaitlistWithoutAFamilySaysWhatToDo() throws {
        let outcome = try real("JoinWaitlist.sin-familia", as: JoinWaitlistResponse.self).joinWaitlist.toDomain()
        guard case .notAvailable(let reason, _) = outcome else {
            Issue.record("Debía ser `WaitlistNotAvailable`")
            return
        }
        #expect(reason == .noFamily)
        #expect(WaitlistJoinViewModel.text(for: reason, message: "") == "La lista de espera es por familia y tu cuenta todavía no tiene una. Pide ayuda en la iglesia para darla de alta.")
    }
}

/// Mis registros con respuestas fijas: el registro (uno por lectura; el último se repite) y lo que contesta pagar, en
/// orden, con lo que se mandó.
private actor Answers: MyRegistrationsRepository {
    nonisolated let id: String
    private var details: [RegistrationDetails]
    private var pays: [PayOutcome]
    private(set) var reads = 0
    /// `expectedBalanceDue` de cada vez que se pidió pagar.
    private(set) var payRequests: [Int] = []

    init(details: [RegistrationDetails], pays: [PayOutcome] = []) {
        id = details[0].id
        self.details = details
        self.pays = pays
    }

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] { [] }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        reads += 1
        return details.count > 1 ? details.removeFirst() : details[0]
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote { throw AppError(.failed) }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome { throw AppError(.failed) }

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        payRequests.append(request.expectedBalanceDue)
        guard !pays.isEmpty else { throw AppError(.failed) }
        return pays.removeFirst()
    }
}
