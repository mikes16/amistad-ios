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

    @Test func theSamePersonAddedAgainAfterAnAnswerIsANewAddition() async {
        let repository = FakeFamilyRepository()
        for _ in 0 ..< 2 {
            let model = form(repository: repository)
            model.name = "Lucía"
            model.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
            await model.save()
            #expect(model.isDone)
        }
        #expect(await repository.keys.map(\.key) == [FamilyKeys.key(1), FamilyKeys.key(2)], "Con respuesta, la llave se gasta")
        #expect(await repository.added.count == 2)
    }

    @Test func aKeyWithoutAnswerIsSpentByAnotherChangeThatGotOne() async throws {
        // «Invitar» a Ana: la API crea la invitación, pero la respuesta se pierde. La pantalla se recarga, la muestra y se
        // cancela. Invitar otra vez es otra invitación (con la misma llave, la API contestaría la cancelada).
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

    @Test func anAnswerToAnotherActionDoesNotSpendTheKeyOfAnAdditionStillOpenForRetry() async throws {
        // «Invitar» a Ana va en camino; «Agregar» a Lucía llega a la API y su respuesta se pierde; contesta la
        // invitación. El reintento de «Agregar», desde la misma hoja, repite su llave: Lucía una sola vez.
        let base = FakeFamilyRepository()
        let repository = SlowInvite(base)
        let screen = family(repository)
        await screen.load()
        let inviting = Task { await screen.invite("p_2") }
        await repository.release.requested()

        let model = form(repository: repository)
        model.name = "Lucía"
        model.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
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

    @Test func anAnswerDoesNotSpendTheKeyOfAnActionStillInFlight() async throws {
        // La misma pantalla invita a Ana (va en camino) y cancela la invitación de Pablo, que contesta. La invitación de
        // Ana llega a la API y su respuesta se pierde: el reintento repite su llave (la API contesta la misma).
        let pablo = member("p_5", "Pablo Ruiz", invitation: Family.Invitation(id: "inv_pablo", expiresAt: nextWeek))
        let base = FakeFamilyRepository(family: Family.sample.with(members: Family.sample.members + [pablo]))
        let repository = SlowInvite(base)
        let screen = family(repository)
        await screen.load()
        let inviting = Task { await screen.invite("p_2") }
        await repository.release.requested()

        await screen.cancelInvitation("p_5")
        #expect(await base.cancellations == ["inv_pablo"])

        await base.loseNextAnswer()
        await repository.release.answer(())
        await inviting.value
        #expect(screen.sharing == nil, "Sin respuesta")

        await screen.load()
        let retrying = Task { await screen.invite("p_2") }
        await repository.release.requested()
        await repository.release.answer(())
        await retrying.value
        let sent = await base.keys.filter { $0.operation == "invite" }.map(\.key)
        #expect(sent.count == 2)
        #expect(Set(sent).count == 1, "La llave de una acción en vuelo no se gasta con otra respuesta")
        let server = try #require(try await base.family()?.members.first { $0.personId == "p_2" }?.invitation)
        #expect(server.id == "inv_1", "Una sola invitación")
        #expect(screen.sharing != nil)
    }

    @Test func theKeyOfAClosedScreenIsSpentByTheNextAnswer() async throws {
        // La hoja de «Agregar» se cerró sin respuesta: nadie puede reintentar desde ahí. Otra respuesta gasta su llave
        // (y la familia se recarga: si llegó, Lucía ya se ve).
        let repository = FakeFamilyRepository()
        var model: MemberFormViewModel? = form(repository: repository)
        model?.name = "Lucía"
        model?.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
        await repository.loseNextAnswer()
        await model?.save()
        model = nil

        let screen = family(repository)
        await screen.load()
        await screen.invite("p_2")
        #expect(screen.sharing != nil)

        let again = form(repository: repository)
        again.name = "Lucía"
        again.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
        await again.save()
        let added = await repository.keys.filter { $0.operation == "add" }.map(\.key)
        #expect(added.count == 2)
        #expect(added[0] != added[1], "Después de otro cambio, otra llave")
    }

    @Test func untilAnotherAnswerAnotherSheetWithTheSameDataRepeatsTheKey() async throws {
        // La hoja se cerró sin respuesta y se abre otra con los mismos datos: sin otra respuesta de por medio, la llave
        // sigue (nunca duplica a la persona).
        let repository = FakeFamilyRepository()
        var model: MemberFormViewModel? = form(repository: repository)
        model?.name = "Lucía"
        model?.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
        await repository.loseNextAnswer()
        await model?.save()
        model = nil

        let again = form(repository: repository)
        again.name = "Lucía"
        again.birthDate = CalendarDay(year: 2019, month: 5, day: 1)
        await again.save()
        #expect(again.isDone)
        #expect(await repository.keys.map(\.key) == [FamilyKeys.key(1), FamilyKeys.key(1)])
        #expect(await repository.added.count == 1)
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
