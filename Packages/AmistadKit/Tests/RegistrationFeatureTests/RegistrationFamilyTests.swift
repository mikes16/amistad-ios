import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Mi familia, que contesta la prueba.
private struct HeldFamily: RegistrationRepository {
    let members = Gate<[FamilyMember]>()

    func family() async throws -> [FamilyMember] { try await members.wait() }
    func quote(_ request: QuoteRequest) async throws -> RegistrationQuote { throw AppError(.failed) }
    func register(_ request: RegistrationRequest, idempotencyKey: UUID) async throws -> RegistrationOutcome { throw AppError(.failed) }
}

/// Mis registros, que contesta la prueba.
private struct HeldUpcoming: MyRegistrationsRepository {
    let lists = Gate<[MyRegistration]>()

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] { try await lists.wait() }
    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails { throw AppError(.failed) }
    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote { throw AppError(.failed) }
    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome { throw AppError(.failed) }
    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome { throw AppError(.failed) }
}

/// Leo, el que se acaba de agregar desde «Agregar a otra persona».
private let leo = FamilyMember(personId: "p_9", name: "Leo Pérez", role: .child, relationship: .child, birthDate: Sample.day("2020-01-01"), isMe: false)

@MainActor
@Suite("Registro: la familia que cambia")
struct RegistrationFamilyTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let familyChanges = FamilyChangeCounter()

    private func flow(_ event: Event = .retreat, family: any RegistrationRepository) -> RegistrationFlowViewModel {
        RegistrationFlowViewModel(
            event: event,
            repository: family,
            registrations: FakeRegistrationRepository(upcoming: []),
            session: session,
            changes: changes,
            now: { Sample.now }
        )
    }

    /// Abre el registro y espera a que cargue la familia.
    private func opened(_ family: HeldFamily, event: Event = .retreat) async -> RegistrationFlowViewModel {
        let model = flow(event, family: family)
        let load = Task { await model.loadFamily() }
        await family.members.requested()
        await family.members.answer(FamilyMember.samples)
        await load.value
        return model
    }

    // MARK: - «Agregar a otra persona»

    @Test func theNewPersonIsChosenIfThereIsRoom() async {
        let family = HeldFamily()
        let model = await opened(family)
        #expect(model.selected == ["p_1"], "Yo, al abrir")

        let added = Task { await model.memberAdded("p_9") }
        await family.members.requested()
        await family.members.answer(FamilyMember.samples + [leo])
        await added.value
        #expect(model.family.value?.map(\.id) == ["p_1", "p_2", "p_3", "p_9"], "La lista del registro se actualiza")
        #expect(model.selected == ["p_1", "p_9"])
        #expect(model.canContinueFromPeople)
    }

    @Test func theNewPersonIsNotChosenIfItDoesNotFit() async {
        let family = HeldFamily()
        let model = await opened(family, event: retreat(registration: rules(maxPartySize: 2)))
        model.toggle("p_2")
        #expect(model.selected == ["p_1", "p_2"])

        let added = Task { await model.memberAdded("p_9") }
        await family.members.requested()
        await family.members.answer(FamilyMember.samples + [leo])
        await added.value
        #expect(model.family.value?.contains { $0.id == "p_9" } == true, "Aparece en la lista")
        #expect(model.selected == ["p_1", "p_2"], "No cabe: no se elige")
    }

    @Test func nobodyIsChosenIfTheNewPersonDidNotArriveOrTheSessionChanged() async {
        let family = HeldFamily()
        let model = await opened(family)

        // La recarga falla: la lista se queda como estaba, se dice con «Reintentar» y lo elegido no se pierde.
        model.toggle("p_2")
        let failed = Task { await model.memberAdded("p_9") }
        await family.members.requested()
        await family.members.fail(AppError(.offline))
        await failed.value
        #expect(model.selected == ["p_1", "p_2"])
        #expect(model.family.value?.count == 3)
        #expect(model.addedMemberProblem == "La persona que agregaste ya está en tu familia, pero no pudimos actualizar esta lista.")

        let retried = Task { await model.retryAddedMember() }
        await family.members.requested()
        #expect(model.addedMemberProblem == nil)
        await family.members.answer(FamilyMember.samples + [leo])
        await retried.value
        #expect(model.selected == ["p_1", "p_2", "p_9"], "Al reintentar, la persona nueva queda elegida")
        #expect(model.addedMemberProblem == nil)
        model.toggle("p_2")
        model.toggle("p_9")

        // Otra sesión mientras recargaba.
        let other = Task { await model.memberAdded("p_9") }
        await family.members.requested()
        session.switchAccount()
        await family.members.answer(FamilyMember.samples + [leo])
        await other.value
        #expect(!model.selected.contains("p_9"))
    }

    @Test func withAnotherSessionNobodyIsChosenEvenIfTheListAlreadyHadThem() async {
        // La carga de al abrir ya trajo a Leo; la de «Agregar» llega con otra sesión.
        let family = HeldFamily()
        let model = flow(family: family)
        let load = Task { await model.loadFamily() }
        await family.members.requested()
        await family.members.answer(FamilyMember.samples + [leo])
        await load.value
        #expect(model.selected == ["p_1"])

        session.switchAccount()
        let added = Task { await model.memberAdded("p_9") }
        await family.members.requested()
        await family.members.answer(FamilyMember.samples + [leo])
        await added.value
        #expect(model.selected == ["p_1"], "No se elige con la sesión de otra cuenta")
    }

    @Test func inTheSummaryTheChoiceIsNotTouched() async {
        let family = HeldFamily()
        let model = await opened(family)
        // Sigue al resumen (la cotización falla: se queda ahí).
        await model.continueFromPeople()
        #expect(model.step == .summary)

        let added = Task { await model.memberAdded("p_9") }
        await family.members.requested()
        await family.members.answer(FamilyMember.samples + [leo])
        await added.value
        #expect(model.selected == ["p_1"], "Lo que se está cotizando no cambia")
    }

    @Test func aCancelledLoadIsNotAnError() async {
        let family = HeldFamily()
        let model = flow(family: family)
        let load = Task { await model.loadFamily() }
        await family.members.requested()
        load.cancel()
        await family.members.fail(CancellationError())
        await load.value
        #expect(model.family == .loading, "Cerrar la hoja no es «Sin conexión»")
    }

    @Test func anOlderLoadThatArrivesLateDoesNotHideTheNewPerson() async {
        let family = HeldFamily()
        let model = flow(family: family)
        // La carga de al abrir sigue en camino cuando se agrega a alguien.
        let first = Task { await model.loadFamily() }
        await family.members.requested()
        let added = Task { await model.memberAdded("p_9") }
        await family.members.requested(2)
        await family.members.answerNewest(FamilyMember.samples + [leo])
        await added.value
        #expect(model.selected.contains("p_9"))

        await family.members.answer(FamilyMember.samples)
        await first.value
        #expect(model.family.value?.map(\.id) == ["p_1", "p_2", "p_3", "p_9"], "La vieja no pisa a la nueva")
        #expect(model.selected.contains("p_9"))
    }

    // MARK: - La barra

    private func bar(_ registrations: any MyRegistrationsRepository) -> RegistrationBarViewModel {
        RegistrationBarViewModel(
            event: .retreat,
            registrations: registrations,
            family: FakeRegistrationRepository(family: FamilyMember.samples),
            session: session,
            changes: changes,
            familyChanges: familyChanges,
            now: { Sample.now }
        )
    }

    @Test func theBarReloadsWhenTheFamilyChanges() async {
        let registrations = HeldUpcoming()
        let model = bar(registrations)
        let before = model.reloadKey
        familyChanges.record()
        #expect(model.reloadKey != before, "Agregar o quitar a alguien vuelve a cargar la barra")

        // Una respuesta pedida antes del cambio se descarta: ya viene la nueva.
        let stale = Task { await model.load() }
        await registrations.lists.requested()
        familyChanges.record()
        await registrations.lists.answer([MyRegistration.samples[0]])
        await stale.value
        #expect(model.status == .open)

        let fresh = Task { await model.load() }
        await registrations.lists.requested()
        await registrations.lists.answer([MyRegistration.samples[0]])
        await fresh.value
        guard case .registered = model.status else {
            Issue.record("La carga de después del cambio sí se muestra")
            return
        }
    }
}
