import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import FamilyFeature

/// Lo que se le pidió a quien se entera de que salí.
@MainActor
private final class Calls {
    var items: [(String, Int)] = []
}

/// Las seis mutaciones de la familia con su `Idempotency-Key`, aceptar otra vez, lo que dice «¿Eres tú?» de mis
/// registros y salir de la familia.
@MainActor
@Suite("Familia: reintentos, aceptar otra vez y salir")
struct FamilyRetriesTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = FamilyChangeCounter()
    private let registrations = RegistrationChangeCounter()
    private let keys = FamilyKeys()
    /// Las llaves de la familia, compartidas por las pantallas de cada prueba (como en la app).
    private let mutations: FamilyMutations

    init() {
        let keys = keys
        mutations = FamilyMutations(makeKey: { keys.next() })
    }

    private func form(_ member: Family.Member? = nil, repository: any FamilyRepository) -> MemberFormViewModel {
        MemberFormViewModel(
            member: member, repository: repository, session: session, changes: changes, now: december8, mutations: mutations
        )
    }

    private func family(
        _ repository: any FamilyRepository, leftFamily: @escaping @MainActor (String, Int) async -> Void = { _, _ in }
    ) -> FamilyViewModel {
        FamilyViewModel(
            repository: repository, session: session, changes: changes, registrationChanges: registrations,
            isSharingEnabled: { true }, now: december8, leftFamily: leftFamily, mutations: mutations
        )
    }

    private func invitation(_ repository: FakeFamilyRepository, session: FixedSession? = nil) -> InvitationViewModel {
        InvitationViewModel(
            token: "tok_1", repository: repository, session: session ?? self.session, changes: changes,
            registrationChanges: registrations, mutations: mutations
        )
    }

    @Test func addingAgainAfterALostAnswerDoesNotAddTheSamePersonTwice() async throws {
        let repository = FakeFamilyRepository()
        let model = form(repository: repository)
        model.name = "Lucía"
        model.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
        await repository.loseNextAnswer()
        await model.save()
        #expect(model.problem != nil, "Sin respuesta: se puede reintentar")
        await model.save()
        #expect(model.isDone)
        #expect(await repository.added.count == 1, "La API contestó lo mismo con la misma llave")
        #expect(await repository.keys.map(\.key) == [FamilyKeys.key(1), FamilyKeys.key(1)])
        #expect(try await repository.family()?.members.filter { $0.name == "Lucía" }.count == 1)

        // Otra persona, después de una respuesta: otra llave.
        let other = form(repository: repository)
        other.name = "Pablo"
        other.birthDate = CalendarDay(year: 2020, month: 1, day: 1)
        await other.save()
        #expect(await repository.keys.last?.key == FamilyKeys.key(2))
    }

    // MARK: - Las dos reglas de las llaves (casos 1 a 6 del encargo)

    /// «Agregar» a Lucía con su fecha de nacimiento, desde una hoja nueva.
    private func addLucia(_ repository: any FamilyRepository) -> MemberFormViewModel {
        let model = form(repository: repository)
        model.name = "Lucía"
        model.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
        return model
    }

    @Test func case1AnAdditionLostWhileAnInvitationIsInFlightRepeatsItsKey() async throws {
        // «Invitar» a Ana va en camino; «Agregar» a Lucía llega a la API y su respuesta se pierde; contesta la
        // invitación. El reintento de «Agregar» repite su llave: Lucía una sola vez.
        let base = FakeFamilyRepository()
        let repository = SlowInvite(base)
        let screen = family(repository)
        await screen.load()
        let inviting = Task { await screen.invite("p_2") }
        await repository.release.requested()

        let model = addLucia(repository)
        await base.loseNextAnswer()
        await model.save()
        #expect(model.problem != nil, "Sin respuesta: se puede reintentar")

        await repository.release.answer(())
        await inviting.value
        #expect(screen.sharing != nil, "La invitación sí contestó")

        await model.save()
        #expect(model.isDone)
        let added = await base.keys.filter { $0.operation == "add" }.map(\.key)
        #expect(added.count == 2)
        #expect(Set(added).count == 1, "El reintento repite la llave de «Agregar»")
        #expect(await base.added.count == 1, "La API contestó lo mismo con la misma llave")
        #expect(try await base.family()?.members.filter { $0.name == "Lucía" }.count == 1)
    }

    @Test func case2InvitingAgainAfterCancellingIsANewInvitation() async throws {
        // «Invitar» a Ana: la API crea la invitación, pero la respuesta se pierde. La pantalla se recarga, la muestra y se
        // cancela (contesta). Invitar otra vez es otra invitación (con la misma llave, la API contestaría la cancelada).
        let repository = FakeFamilyRepository()
        let model = family(repository)
        await model.load()
        await repository.loseNextAnswer()
        await model.invite("p_2")
        #expect(model.sharing == nil)
        await model.load()
        let lost = try #require(model.state.value?.members.first { $0.personId == "p_2" }?.invitation)
        await model.cancelInvitation("p_2")
        await model.invite("p_2")
        let sent = await repository.keys.filter { $0.operation == "invite" }.map(\.key)
        #expect(sent.count == 2)
        #expect(sent[0] != sent[1], "Otra llave después de cancelar")
        let shown = try #require(model.state.value?.members.first { $0.personId == "p_2" }?.invitation)
        let server = try #require(try await repository.family()?.members.first { $0.personId == "p_2" }?.invitation)
        #expect(shown.id != lost.id)
        #expect(shown.id == server.id, "Lo que se ve es la invitación vigente")
        #expect(model.sharing != nil)
    }

    @Test func case3InvitingAgainAfterLosingTheAnswersOfInvitingAndCancellingIsNeverTheCancelledOne() async throws {
        // Las dos respuestas se pierden: la de invitar y la de cancelar. Intentar cancelar ya gastó la llave de la
        // invitación: invitar otra vez es una invitación nueva, nunca la cancelada (un enlace muerto).
        let repository = FakeFamilyRepository()
        let model = family(repository)
        await model.load()
        await repository.loseNextAnswer()
        await model.invite("p_2")
        await model.load()
        let lost = try #require(model.state.value?.members.first { $0.personId == "p_2" }?.invitation)
        await repository.loseNextAnswer()
        await model.cancelInvitation("p_2")
        #expect(await repository.cancellations == [lost.id], "Se canceló en la API, sin respuesta")
        #expect(model.notice != nil, "Sin respuesta: se dice")

        await model.invite("p_2")
        let sent = await repository.keys.filter { $0.operation == "invite" }.map(\.key)
        #expect(sent.count == 2)
        #expect(sent[0] != sent[1], "El intento de cancelar gastó la llave de la invitación")
        let server = try #require(try await repository.family()?.members.first { $0.personId == "p_2" }?.invitation)
        let shown = try #require(model.state.value?.members.first { $0.personId == "p_2" }?.invitation)
        #expect(server.id != lost.id, "La API creó otra")
        #expect(shown.id == server.id, "Lo que se ve y se comparte es la vigente")
        #expect(model.sharing != nil)
    }

    @Test func case4AddingAgainFromAnotherSheetAfterAnotherAnswerDoesNotDuplicate() async throws {
        // «Agregar» sin respuesta, la hoja se cierra, contesta otra mutación, y se agrega otra vez con los mismos datos
        // desde otra hoja: solo su propia respuesta gasta la llave de «Agregar». Lucía una vez.
        let repository = FakeFamilyRepository()
        var model: MemberFormViewModel? = addLucia(repository)
        await repository.loseNextAnswer()
        await model?.save()
        model = nil

        let screen = family(repository)
        await screen.load()
        await screen.invite("p_2")
        #expect(screen.sharing != nil, "Otra mutación contestó")

        let again = addLucia(repository)
        await again.save()
        #expect(again.isDone)
        let added = await repository.keys.filter { $0.operation == "add" }.map(\.key)
        #expect(added == [FamilyKeys.key(1), FamilyKeys.key(1)], "La misma llave")
        #expect(await repository.added.count == 1)
        #expect(try await repository.family()?.members.filter { $0.name == "Lucía" }.count == 1)
    }

    @Test func case4AlsoWhenTheOtherAnswerIsFromAnActionThatWasAlreadyInFlight() async throws {
        // La invitación ya iba en camino antes de «Agregar»; contesta después de que la hoja se cerró.
        let base = FakeFamilyRepository()
        let repository = SlowInvite(base)
        let screen = family(repository)
        await screen.load()
        let inviting = Task { await screen.invite("p_2") }
        await repository.release.requested()

        var model: MemberFormViewModel? = addLucia(repository)
        await base.loseNextAnswer()
        await model?.save()
        model = nil
        await repository.release.answer(())
        await inviting.value
        #expect(screen.sharing != nil)

        let again = addLucia(repository)
        await again.save()
        #expect(again.isDone)
        #expect(Set(await base.keys.filter { $0.operation == "add" }.map(\.key)).count == 1)
        #expect(await base.added.count == 1)
    }

    /// Manda `action` directo a las llaves (sin pantalla): con respuesta, o sin ella (sin conexión). Devuelve la llave.
    @discardableResult
    private func send(_ action: FamilyMutations.Action, answered: Bool = true) async -> UUID {
        var sent: UUID?
        _ = try? await mutations.run(action) { key -> Void in
            sent = key
            if !answered { throw AppError(.offline) }
        }
        return sent ?? UUID()
    }

    @Test func case5LeavingAfterJoiningAgainIsANewIntention() async {
        // Salir sin respuesta, volver a entrar por invitación y salir otra vez: la segunda salida lleva otra llave
        // (con la de antes, la API contestaría «saliste» sin sacarme).
        let first = await send(.leave, answered: false)
        await send(.accept(token: "tok_1"), answered: false)
        let second = await send(.leave, answered: false)
        #expect(first != second)
    }

    @Test func case5AcceptingAfterLeavingIsANewIntention() async {
        let first = await send(.accept(token: "tok_1"), answered: false)
        await send(.leave, answered: false)
        let second = await send(.accept(token: "tok_1"), answered: false)
        #expect(first != second)
    }

    @Test func case5InvitingAfterMakingThePersonAChildAndAnAdultAgainIsANewIntention() async {
        // Hacerla hijo cancela su invitación: la invitación de después es otra.
        let first = await send(.invite(personId: "p_2"), answered: false)
        await send(.update(personId: "p_2", changes: MemberChanges(role: .child)))
        await send(.update(personId: "p_2", changes: MemberChanges(role: .adult)))
        let second = await send(.invite(personId: "p_2"), answered: false)
        #expect(first != second)
    }

    @Test func case5TheSameActionWithOtherDataOnTheSameSubjectSpendsTheKey() async {
        // Hijo sin respuesta, adulto, e hijo otra vez: la segunda vez «hijo» es otra intención.
        let first = await send(.update(personId: "p_2", changes: MemberChanges(role: .child)), answered: false)
        await send(.update(personId: "p_2", changes: MemberChanges(role: .adult)), answered: false)
        let second = await send(.update(personId: "p_2", changes: MemberChanges(role: .child)), answered: false)
        #expect(first != second)
    }

    @Test func anActionOnAnotherSubjectDoesNotSpendTheKey() async {
        // Lo de otra persona (o de mi cuenta) no gasta la llave de una invitación sin respuesta.
        let first = await send(.invite(personId: "p_2"), answered: false)
        await send(.update(personId: "p_3", changes: MemberChanges(name: "Mateo José")))
        await send(.leave)
        await send(.add(NewMember(name: "Lucía", role: .child, relationship: .child, birthDate: nil)))
        #expect(await send(.invite(personId: "p_2"), answered: false) == first)
    }

    @Test func case6TheSamePersonAddedAgainAfterAnAnswerIsANewAddition() async {
        let repository = FakeFamilyRepository()
        for _ in 0 ..< 2 {
            let model = addLucia(repository)
            await model.save()
            #expect(model.isDone)
        }
        #expect(await repository.keys.map(\.key) == [FamilyKeys.key(1), FamilyKeys.key(2)], "Con respuesta, la llave se gasta")
        #expect(await repository.added.count == 2)
    }

    @Test func aLateAnswerOnlySpendsItsOwnKey() async throws {
        // Invitar sale (K1) y tarda; cancelar gasta la entrada; invitar otra vez sale con K2 y pierde su respuesta.
        // La respuesta tardía de K1 no gasta K2: el reintento repite K2.
        let gate = Gate<Void>()
        let slow = Task { @MainActor [mutations] in
            try await mutations.run(.invite(personId: "p_2")) { _ in try await gate.wait() }
        }
        await gate.requested()
        _ = try? await mutations.runWithoutKey(.cancelInvitation(personId: "p_2")) {}
        let second = await send(.invite(personId: "p_2"), answered: false)
        await gate.answer(())
        try await slow.value
        #expect(second != FamilyKeys.key(1))
        #expect(await send(.invite(personId: "p_2"), answered: false) == second, "La respuesta de K1 no gastó K2")
    }

    /// Errores con que puede terminar un envío, y si dicen que la API no hizo nada (los de la lista de `FamilyMutations`).
    private static let errors: [(any Error, refused: Bool)] = [
        (AppError(.offline), false),
        (AppError(.failed), false),
        (AppError(.failed, code: "idempotency_in_progress"), false),
        (AppError(.failed, code: "internal_error"), false),
        (AppError(.sessionUnverified, code: "unauthenticated"), false),
        (AppError(.failed, code: "codigo_nuevo"), false),
        (AppError(.maintenance, code: "maintenance"), true),
        (AppError(.updateRequired, code: "update_required"), true),
        (AppError(.failed, code: "rate_limited"), true),
        (AppError(.unauthenticated, code: "unauthenticated"), true),
        (AppError(.failed, code: "feature_disabled"), true),
        (AppError(.failed, code: "not_found"), true),
        (MemberRejected(fields: [.name: "Escribe su nombre."]), true),
    ]

    @Test func onAPersonAnErrorWithWhichTheAPISaysItDidNothingSpendsTheKey() async {
        // Invitar (y lo demás que no es «Agregar»): gastar es inofensivo; repetir una llave vieja, no.
        for (error, refused) in Self.errors {
            let mutations = FamilyMutations()
            var sent: [UUID] = []
            for _ in 0 ..< 2 {
                _ = try? await mutations.run(.invite(personId: "p_2")) { key -> Void in
                    sent.append(key)
                    throw error
                }
            }
            #expect((sent[0] != sent[1]) == refused, "\(error)")
        }
    }

    @Test func noErrorSpendsTheKeyOfAnAddition() async {
        // Mantenimiento, versión, límite o sesión llegan antes de que la API mire la llave: no dicen nada del envío
        // anterior. Solo una respuesta con datos gasta la llave de «Agregar».
        let lucia = NewMember(name: "Lucía", role: .child, relationship: .child, birthDate: nil)
        for (error, _) in Self.errors {
            let mutations = FamilyMutations()
            var sent: [UUID] = []
            for _ in 0 ..< 2 {
                _ = try? await mutations.add(lucia) { key -> Family.Member in
                    sent.append(key)
                    throw error
                }
            }
            #expect(sent[0] == sent[1], "\(error)")
        }
    }

    @Test(arguments: ["maintenance", "update_required", "rate_limited", "unauthenticated", "feature_disabled"])
    func aRefusalToTheRetryOfALostAdditionDoesNotDuplicate(code: String) async throws {
        // «Agregar» llega y su respuesta se pierde; el reintento recibe un código de antes de mirar la llave (un despliegue:
        // mantenimiento); se reintenta otra vez. Lucía una sola vez.
        let repository = FakeFamilyRepository()
        let model = addLucia(repository)
        await repository.loseNextAnswer()
        await model.save()
        await repository.setFailure(AppError(APIError.server([ServerError(message: "", code: code)])))
        await model.save()
        #expect(model.problem != nil, "Se dice el rechazo")
        await repository.setFailure(nil)
        await model.save()
        #expect(model.isDone)
        let added = await repository.keys.filter { $0.operation == "add" }.map(\.key)
        #expect(Set(added).count == 1, "La misma llave después del rechazo")
        #expect(await repository.added.count == 1)
        #expect(try await repository.family()?.members.filter { $0.name == "Lucía" }.count == 1)
    }

    @Test func twoEqualAdditionsAtTheSameTimeAreOne() async throws {
        // La primera hoja va en vuelo; otra hoja manda los mismos datos: no se manda otra vez, espera el resultado de la
        // primera. Un solo envío, una persona, las dos con la misma respuesta.
        let base = FakeFamilyRepository()
        let repository = SlowAdd(base)
        let first = addLucia(repository)
        let second = addLucia(repository)
        let one = Task { await first.save() }
        await repository.release.requested()
        let two = Task { await second.save() }
        var tries = 0
        while !second.isSaving, tries < 1000 {
            await Task.yield()
            tries += 1
        }
        #expect(second.isSaving)
        await repository.release.answer(())
        await one.value
        await two.value
        #expect(first.isDone)
        #expect(second.isDone)
        #expect(await base.keys.filter { $0.operation == "add" }.count == 1, "Un solo envío")
        #expect(await base.added.count == 1)
    }

    @Test func twoEqualAdditionsAtTheSameTimeShareTheError() async throws {
        // Si el primero falla sin respuesta, el que esperaba recibe el mismo error; el reintento repite la llave.
        let base = FakeFamilyRepository()
        let repository = SlowAdd(base)
        let first = addLucia(repository)
        let second = addLucia(repository)
        let one = Task { await first.save() }
        await repository.release.requested()
        let two = Task { await second.save() }
        var tries = 0
        while !second.isSaving, tries < 1000 {
            await Task.yield()
            tries += 1
        }
        await repository.release.fail(AppError(.offline))
        await one.value
        await two.value
        #expect(first.problem != nil)
        #expect(second.problem == first.problem, "El mismo resultado")
        #expect(await base.keys.isEmpty, "No llegó nada a la API")

        let retry = Task { await second.save() }
        await repository.release.requested()
        await repository.release.answer(())
        await retry.value
        #expect(second.isDone)
        #expect(await base.added.count == 1)
        #expect(await repository.sent == [FamilyKeys.key(1), FamilyKeys.key(1)], "El reintento repite la llave")
    }

    @Test func theKeysAreOfTheAccount() async {
        // A agrega a Lucía y la respuesta se pierde; entra B en el mismo teléfono y agrega los mismos datos (contesta);
        // vuelve A y reintenta: su llave sigue ahí.
        final class Current { var account: String? = "cuenta-A" }
        let current = Current()
        let keys = FamilyKeys()
        let mutations = FamilyMutations(account: { current.account }, makeKey: { keys.next() })
        let lucia = NewMember(name: "Lucía", role: .child, relationship: .child, birthDate: nil)
        let member = Family.sample.members[2]
        var sent: [String: [UUID]] = [:]
        func add(answered: Bool) async {
            _ = try? await mutations.add(lucia) { key -> Family.Member in
                sent[current.account ?? "-", default: []].append(key)
                if !answered { throw AppError(.offline) }
                return member
            }
        }
        await add(answered: false)
        current.account = "cuenta-B"
        await add(answered: true)
        current.account = "cuenta-A"
        await add(answered: true)
        #expect(sent["cuenta-A"]?.count == 2)
        #expect(sent["cuenta-A"]?[0] == sent["cuenta-A"]?[1], "La respuesta de B no gastó la llave de A")
        #expect(sent["cuenta-B"]?[0] != sent["cuenta-A"]?[0], "Cada cuenta con la suya")
    }

    @Test func knownLimitAddingAgainAfterRemovingTheLostAdditionRepeatsTheKeyOnce() async throws {
        // Límite aceptado: «Agregar» sin respuesta, quitar a esa persona y agregarla otra vez con los mismos datos
        // repite la llave una vez (la API contesta lo guardado y no agrega a nadie); el siguiente intento la agrega.
        let repository = FakeFamilyRepository()
        let model = addLucia(repository)
        await repository.loseNextAnswer()
        await model.save()
        let lucia = try #require(try await repository.family()?.members.first { $0.name == "Lucía" })
        let remove = form(lucia, repository: repository)
        await remove.remove()
        #expect(remove.isDone)

        let again = addLucia(repository)
        await again.save()
        #expect(await repository.added.count == 1, "La misma llave: la API contesta lo guardado")
        let third = addLucia(repository)
        await third.save()
        #expect(await repository.added.count == 2, "Esa respuesta gastó la llave")
        #expect(try await repository.family()?.members.filter { $0.name == "Lucía" }.count == 1)
    }

    @Test func editingRemovingInvitingLeavingAndAcceptingRepeatTheirKeyAfterALostAnswer() async throws {
        let repository = FakeFamilyRepository()
        let ana = try #require(Family.sample.members.first { $0.personId == "p_2" })
        let mateo = try #require(Family.sample.members.first { $0.personId == "p_3" })

        let edit = form(mateo, repository: repository)
        edit.name = "Mateo José"
        await repository.loseNextAnswer()
        await edit.save()
        await edit.save()

        let remove = form(mateo, repository: repository)
        await repository.loseNextAnswer()
        await remove.remove()
        await remove.remove()

        let screen = family(repository)
        await screen.load()
        await repository.loseNextAnswer()
        await screen.invite(ana.personId)
        await screen.invite(ana.personId)

        await repository.loseNextAnswer()
        await screen.leave()
        await screen.leave()

        let accept = invitation(repository)
        await accept.load()
        await repository.loseNextAnswer()
        await accept.accept()
        await accept.accept()

        let sent = await repository.keys
        #expect(sent.map(\.operation) == ["update", "update", "remove", "remove", "invite", "invite", "leave", "leave", "accept", "accept"])
        for pair in stride(from: 0, to: sent.count, by: 2) {
            #expect(sent[pair].key == sent[pair + 1].key, "\(sent[pair].operation): la misma llave al reintentar")
        }
        #expect(Set(sent.map(\.key)).count == 5, "Cada acción con la suya")
    }

    @Test func acceptingAgainAnInvitationIAlreadyAcceptedIsSuccess() async {
        // El primer intento me unió pero su respuesta se perdió; el segundo contesta la familia.
        let repository = FakeFamilyRepository()
        let model = invitation(repository)
        await model.load()
        await repository.loseNextAnswer()
        await model.accept()
        #expect(model.outcome == nil)
        await model.accept()
        #expect(model.outcome == .joinedBefore(members: "Daniel Ramírez, Ana Torres, Mateo y Emma"))
        #expect(changes.version > 0)
        #expect(registrations.version > 0, "Mis registros y boletos cambian de familia")
    }

    @Test func areYouMeSaysHowManyOfMyRegistrationsWouldBeShared() async {
        let preview = InvitationPreview(
            inviterName: "Daniel Ramírez", invitedName: "Ana Torres", expiresAt: InvitationPreview.sample.expiresAt, registrationsToShare: 3
        )
        let model = invitation(FakeFamilyRepository(invitation: preview))
        await model.load()
        #expect(model.registrationsNote == "3 registros vigentes tuyos pasan a verse en la familia de Daniel Ramírez.")

        let one = invitation(FakeFamilyRepository(invitation: InvitationPreview(
            inviterName: "", invitedName: "Ana", expiresAt: preview.expiresAt, registrationsToShare: 1
        )))
        await one.load()
        #expect(one.registrationsNote == "1 registro vigente tuyo pasa a verse en esa familia.")

        // Sin sesión la API no lo dice; sin registros, nada que decir.
        for count in [nil, 0] as [Int?] {
            let none = invitation(FakeFamilyRepository(invitation: InvitationPreview(
                inviterName: "Daniel", invitedName: "Ana", expiresAt: preview.expiresAt, registrationsToShare: count
            )))
            await none.load()
            #expect(none.registrationsNote == nil)
        }
    }

    @Test func leavingSaysWhatReallyHappensAndTellsWhoKeepsTheTickets() async {
        #expect(FamilyViewModel.leaveMessage.contains("Se van contigo los registros donde la única persona con lugar eres tú"))
        #expect(FamilyViewModel.leaveMessage.contains("dejas de verlos y de ver sus boletos"))
        #expect(!FamilyViewModel.leaveMessage.contains("los sigues viendo"))

        let left = Calls()
        let model = family(FakeFamilyRepository(), leftFamily: { left.items.append(($0, $1)) })
        await model.load()
        await model.leave()
        #expect(left.items.map(\.0) == ["p_1"], "Con mi persona: los boletos guardados que ya no me tocan se quitan")
        #expect(left.items.map(\.1) == [session.generation])
        #expect(model.notice?.message == "Tu cuenta quedó en una familia propia, con los registros donde solo vas tú. Los demás se quedaron en la familia.")
    }
}

/// Como `FakeFamilyRepository`, pero agregar espera a que la prueba lo suelte (o lo haga fallar sin llegar a la API);
/// anota las llaves con que se mandó.
private final class SlowAdd: FamilyRepository, @unchecked Sendable {
    let base: FakeFamilyRepository
    let release = Gate<Void>()
    private let lock = NSLock()
    private var keys: [UUID] = []

    init(_ base: FakeFamilyRepository) {
        self.base = base
    }

    /// Las llaves con que se mandó «Agregar», en orden.
    var sent: [UUID] { lock.withLock { keys } }

    func family() async throws -> Family? { try await base.family() }
    func add(_ member: NewMember, idempotencyKey: UUID) async throws -> Family.Member {
        lock.withLock { keys.append(idempotencyKey) }
        try await release.wait()
        return try await base.add(member, idempotencyKey: idempotencyKey)
    }
    func update(_ personId: String, changes: MemberChanges, idempotencyKey: UUID) async throws -> Family.Member {
        try await base.update(personId, changes: changes, idempotencyKey: idempotencyKey)
    }
    func remove(_ personId: String, idempotencyKey: UUID) async throws -> MemberRemoval { try await base.remove(personId, idempotencyKey: idempotencyKey) }
    func invite(_ personId: String, idempotencyKey: UUID) async throws -> CreatedInvitation { try await base.invite(personId, idempotencyKey: idempotencyKey) }
    func cancelInvitation(id: String) async throws -> InvitationCancellation { try await base.cancelInvitation(id: id) }
    func leave(idempotencyKey: UUID) async throws -> LeaveOutcome { try await base.leave(idempotencyKey: idempotencyKey) }
    func invitation(token: String) async throws -> InvitationPreview? { try await base.invitation(token: token) }
    func accept(token: String, idempotencyKey: UUID) async throws -> AcceptOutcome { try await base.accept(token: token, idempotencyKey: idempotencyKey) }
}

/// Como `FakeFamilyRepository`, pero invitar espera a que la prueba lo suelte: mientras, sigue en camino.
private final class SlowInvite: FamilyRepository, Sendable {
    let base: FakeFamilyRepository
    let release = Gate<Void>()

    init(_ base: FakeFamilyRepository) {
        self.base = base
    }

    func family() async throws -> Family? { try await base.family() }
    func add(_ member: NewMember, idempotencyKey: UUID) async throws -> Family.Member { try await base.add(member, idempotencyKey: idempotencyKey) }
    func update(_ personId: String, changes: MemberChanges, idempotencyKey: UUID) async throws -> Family.Member {
        try await base.update(personId, changes: changes, idempotencyKey: idempotencyKey)
    }
    func remove(_ personId: String, idempotencyKey: UUID) async throws -> MemberRemoval { try await base.remove(personId, idempotencyKey: idempotencyKey) }
    func invite(_ personId: String, idempotencyKey: UUID) async throws -> CreatedInvitation {
        try await release.wait()
        return try await base.invite(personId, idempotencyKey: idempotencyKey)
    }
    func cancelInvitation(id: String) async throws -> InvitationCancellation { try await base.cancelInvitation(id: id) }
    func leave(idempotencyKey: UUID) async throws -> LeaveOutcome { try await base.leave(idempotencyKey: idempotencyKey) }
    func invitation(token: String) async throws -> InvitationPreview? { try await base.invitation(token: token) }
    func accept(token: String, idempotencyKey: UUID) async throws -> AcceptOutcome { try await base.accept(token: token, idempotencyKey: idempotencyKey) }
}
