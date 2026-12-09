@testable import AmistadAPI
import AmistadCore
import Foundation
import Testing
@testable import RegistrationFeature

/// Lo que cambió con el paso de dinero de la API (respuestas reales del backend local, `Responses/Real/*.funcion-cancelada*`
/// y `*.evento-cancelado*`): una obra con dos funciones; la iglesia cancela la del jueves (con un apartado en efectivo de
/// Ana y un registro pagado de Bruno, que ya entró) y cancela un concierto completo (con otro apartado de Ana).
/// Antes de que el worker los cancele, `payRegistration` contesta `HoldExpired` y `cancellationQuote` el 100 %; después,
/// los registros quedan cancelados, con sus boletos anulados.
@MainActor
@Suite("Registro: lo que cancela la iglesia (respuestas reales del paso 9b)")
struct CancelledByChurchTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    /// El 9 de diciembre, cuando se cancelaron (la fecha límite de pago era el 11).
    private let now = Sample.date("2026-12-09T16:00:00Z")

    private func real<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
        try response("Real/\(name)", as: type)
    }

    private func registration(_ name: String) throws -> RegistrationDetails {
        try real(name, as: RegistrationResponse.self).registration.toDomain()
    }

    private func detail(_ repository: Scripted) -> RegistrationDetailViewModel {
        RegistrationDetailViewModel(
            id: repository.id, repository: repository, session: session, changes: changes,
            checkout: CardCheckout(
                registrations: repository, sheet: PreviewCardSheet(results: []), session: session,
                submitted: SubmittedCardPayments(), sleep: { _ in }, now: { [now] in now }
            ),
            now: { [now] in now }
        )
    }

    /// Nada de lo que se dice insinúa que la persona canceló.
    private func saysNothingAboutThePerson(_ texts: [String?]) {
        for text in texts.compactMap({ $0 }) {
            #expect(!text.lowercased().contains("cancelaste"), "\(text)")
            #expect(!text.contains("Cancelamos tu registro"), "\(text)")
        }
    }

    @Test func aRegistrationCancelledWithItsSessionSaysWhatHappensAndOffersNothing() async throws {
        let details = try registration("Registration.funcion-cancelada-pagado")
        #expect(details.status == .cancelled)
        #expect(!details.event.cancelled, "Solo se canceló la función: el contrato no dice más")
        let content = RegistrationContent(details, now: now)
        #expect(content.badge == StatusBadge(text: "Cancelado", tone: .neutral))
        #expect(content.statusNote == "Este registro se canceló y sus lugares quedaron libres. Si fue porque la iglesia canceló la función, lo que pagaste se te devuelve completo.")
        #expect(content.terms.isEmpty, "Las reglas para cancelar (su 50 %) ya no aplican")
        #expect(!content.canCancel)
        #expect(content.ticketCount == 0, "Su boleto se anuló")
        saysNothingAboutThePerson([content.statusNote, content.badge?.text] + content.terms)

        let model = detail(Scripted(details: [details]))
        await model.load()
        #expect(model.payTitle(at: now) == nil)
    }

    @Test func aRegistrationOfACancelledEventSaysTheChurchCancelledIt() throws {
        let content = RegistrationContent(try registration("Registration.evento-cancelado-apartado"), now: now)
        #expect(content.badge == StatusBadge(text: "Evento cancelado", tone: .warning))
        #expect(content.statusNote == "La iglesia canceló el evento. Si tu registro seguía activo, lo que pagaste se te devuelve completo.")
        #expect(content.terms.isEmpty)
        #expect(!content.canCancel)
        saysNothingAboutThePerson([content.statusNote, content.badge?.text])
    }

    @Test func myEventsListsThemAsCancelledWithNothingToPay() throws {
        let list = try real("MyRegistrations.funcion-cancelada", as: MyRegistrationsResponse.self).registrations.map { $0.toDomain() }
        let rows = list.map { MyEventRow($0, now: now) }
        #expect(rows.map(\.badge?.text) == ["Evento cancelado", "Cancelado"])
        #expect(rows.map(\.detail) == [nil, nil], "Ni «Falta pagar» ni el reloj del apartado")
    }

    @Test func itsTicketIsVoidOffersNeitherWalletNorSharingAndLeavesWhatIsSaved() async throws {
        let ticket = try real("Ticket.funcion-cancelada", as: TicketResponse.self).ticket.toDomain()
        #expect(ticket.status == .void)
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        // Guardado sin señal cuando todavía servía.
        let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Ticket.funcion-cancelada", withExtension: "json", subdirectory: "Responses/Real")))
        let active = try GraphQLClient.decode(
            TicketResponse.self, from: Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"void\"", with: "\"active\"").utf8), status: 200
        ).ticket.toDomain()
        await offline.save([active], at: now, generation: session.generation)
        #expect(await offline.saved()?.tickets.map(\.id) == [ticket.id])

        let model = TicketViewModel(
            ticket: ticket, repository: FakeTicketsRepository(), passes: FakeTicketsRepository(), offline: offline, session: session,
            isWalletEnabled: { true }, now: { [now] in now }
        )
        #expect(model.content.validity == .void)
        #expect(!model.showsWallet)
        #expect(!model.canShare)

        // La lista de boletos ya no lo trae: al guardarla, deja de estar guardado.
        let tickets = try real("Tickets.funcion-cancelada", as: TicketsResponse.self).tickets.map { $0.toDomain() }
        #expect(tickets.isEmpty)
        await offline.save(tickets, at: now, generation: session.generation)
        #expect(await offline.saved()?.tickets.isEmpty == true)
    }

    @Test func payingAHoldOfACancelledSessionSaysWhatTheAPISaysAndIsNotOfferedAgain() async throws {
        let before = try registration("Registration.funcion-cancelada-antes-del-barrido")
        #expect(before.status == .pendingPayment, "El worker todavía no lo cancela")
        let refusal = try real("PayRegistration.funcion-cancelada", as: PayRegistrationResponse.self).payRegistration.toDomain()
        let model = detail(Scripted(details: [before], pays: [refusal]))
        await model.load()
        #expect(model.payTitle(at: now) == "Pagar $250 con tarjeta")
        await model.payByCard()
        #expect(model.dialog == .notice(
            title: "Ya no se puede pagar",
            message: "La función se canceló: este registro ya no se paga. Lo que hayas pagado se te devuelve completo."
        ))
        #expect(model.payTitle(at: now) == nil, "No se ofrece pagar otra vez")
        #expect(changes.version == 1)
    }

    @Test func payingAHoldOfACancelledEventIsNotOffered() async throws {
        let refusal = try real("PayRegistration.evento-cancelado", as: PayRegistrationResponse.self).payRegistration.toDomain()
        #expect(refusal == .holdExpired(message: "El evento se canceló: este registro ya no se paga. Lo que hayas pagado se te devuelve completo."))
        // El apartado del concierto antes de que el worker lo cancele (sigue pendiente): con el evento cancelado no se
        // ofrece pagar, porque lo que contestaría es eso.
        let pending = try registration("Registration.evento-cancelado-apartado").replacing(status: .pendingPayment, balanceDue: 25000)
        let model = detail(Scripted(details: [pending], pays: [refusal]))
        await model.load()
        #expect(model.payTitle(at: now) == nil)
        #expect(model.state.value?.statusNote == "La iglesia canceló el evento. Si tu registro seguía activo, lo que pagaste se te devuelve completo.")
        #expect(model.state.value?.terms.isEmpty == true, "Lo que cancela la iglesia se devuelve completo: las reglas no aplican")
    }

    @Test func payingWhatTheChurchAlreadyCancelledDoesNotSayTheHoldExpired() async throws {
        // Ya cancelado, la API contesta «Venció el apartado»: se vuelve a leer el registro y se dice que se canceló.
        let before = try registration("Registration.funcion-cancelada-antes-del-barrido")
        let after = try registration("Registration.funcion-cancelada-apartado")
        let refusal = try real("PayRegistration.funcion-cancelada-ya-cancelado", as: PayRegistrationResponse.self).payRegistration.toDomain()
        #expect(refusal == .holdExpired(message: "Venció el apartado. Empieza el registro de nuevo."))
        let model = detail(Scripted(details: [before, after], pays: [refusal]))
        await model.load()
        await model.payByCard()
        #expect(model.dialog == .notice(
            title: "Este registro se canceló",
            message: "Este registro se canceló y sus lugares quedaron libres. Si fue porque la iglesia canceló la función, lo que pagaste se te devuelve completo."
        ))
        #expect(model.state.value?.badge == StatusBadge(text: "Cancelado", tone: .neutral))
        #expect(model.payTitle(at: now) == nil)
    }

    @Test func cancellingWhatTheChurchCancelledShowsTheFullRefundEvenIfSomeoneEntered() async throws {
        // Bruno ya entró; la iglesia canceló su función: la API dice que se puede cancelar, con el 100 %.
        let quote = try real("CancellationQuote.funcion-cancelada-ya-entro", as: CancellationQuoteResponse.self).cancellationQuote.toDomain()
        #expect(quote.allowed)
        #expect(quote.refundPercent == 100)
        #expect(quote.refund == 25000)
        let model = detail(Scripted(details: [try registration("Registration.funcion-cancelada-antes-del-barrido")], quote: quote))
        await model.load()
        await model.requestCancellation()
        #expect(model.dialog == .confirmCancellation(
            message: "Se liberan los lugares de todas las personas del registro. Te devolveremos $250 (100 %)."
        ))
    }
}

/// Mis registros con respuestas fijas: el registro (uno por lectura; el último se repite), la cotización y lo que
/// contesta pagar.
private actor Scripted: MyRegistrationsRepository {
    nonisolated let id: String
    private var details: [RegistrationDetails]
    private let quote: CancellationQuote?
    private var pays: [PayOutcome]

    init(details: [RegistrationDetails], quote: CancellationQuote? = nil, pays: [PayOutcome] = []) {
        id = details[0].id
        self.details = details
        self.quote = quote
        self.pays = pays
    }

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] { [] }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        details.count > 1 ? details.removeFirst() : details[0]
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        guard let quote else { throw AppError(.failed) }
        return quote
    }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome { throw AppError(.failed) }

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        guard !pays.isEmpty else { throw AppError(.failed) }
        return pays.removeFirst()
    }
}
