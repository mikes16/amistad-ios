import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import FamilyFeature

@MainActor
@Suite("Familia: «Mi familia»")
struct FamilyViewModelTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = FamilyChangeCounter()
    private let registrations = RegistrationChangeCounter()

    private func open(
        _ repository: any FamilyRepository = FakeFamilyRepository(),
        upcoming: (any UpcomingRegistrationsRepository)? = nil,
        sharing: @escaping @MainActor () -> Bool = { true }
    ) -> FamilyViewModel {
        FamilyViewModel(
            repository: repository,
            session: session,
            changes: changes,
            registrationChanges: registrations,
            upcoming: upcoming,
            isSharingEnabled: sharing,
            now: december8
        )
    }

    // MARK: - Lo que se muestra

    @Test func adultsFirstThenChildrenWithWhatEachOneIs() async {
        let model = open()
        await model.load()
        #expect(model.adults.map(\.name) == ["Daniel Ramírez", "Ana Torres"])
        #expect(model.children.map(\.name) == ["Mateo", "Emma"])

        let me = model.adults[0]
        #expect(me.detail == "Tú")
        #expect(me.status == .account)
        #expect(!me.isEditable, "Mis datos se cambian en «Mi cuenta»")
        #expect(!me.canInvite)

        let ana = model.adults[1]
        #expect(ana.detail == "Cónyuge")
        #expect(ana.status == .noAccount)
        #expect(ana.isEditable)
        #expect(ana.canInvite)
        #expect(!ana.isInvited)

        // Las edades, al 8 de diciembre de 2026.
        #expect(model.children[0].detail == "Hijo o hija · 9 años")
        #expect(model.children[0].status == .none, "Un hijo no puede tener cuenta")
        #expect(!model.children[0].canInvite)
        #expect(model.children[1].detail == "Hijo o hija · 1 año")
        #expect(model.canLeave)
        #expect(model.inviteHint?.hasPrefix("Ana ya aparece en tus registros") == true)
    }

    @Test func anotherAdultWithAccountIsNeitherEditedNorInvited() async {
        let family = Family(id: "f", members: [
            member("p_1", "Daniel", relationship: .founder, isMe: true, hasAccount: true),
            member("p_2", "Ana", hasAccount: true),
            member("p_3", "Mamá", relationship: .parent, birthDate: CalendarDay(year: 2026, month: 3, day: 1)),
        ])
        let model = open(FakeFamilyRepository(family: family))
        await model.load()
        #expect(model.adults[1].status == .account)
        #expect(!model.adults[1].isEditable)
        #expect(!model.adults[1].canInvite)
        #expect(model.makeForm(for: "p_2") == nil, "A quien tiene cuenta no se le edita desde aquí")
        #expect(model.makeForm(for: "p_1") == nil, "A mí tampoco")
        #expect(model.makeForm(for: "p_3")?.isEditing == true)
        #expect(model.adults[2].detail == "Papá o mamá · Menos de 1 año")
    }

    @Test func anInvitationShowsUntilWhenAndAnExpiredOneDoesNot() async {
        let until = CalendarDay(year: 2026, month: 12, day: 12).date!
        let family = Family(id: "f", members: [
            member("p_1", "Daniel", relationship: .founder, isMe: true, hasAccount: true),
            member("p_2", "Ana", invitation: Family.Invitation(id: "inv_1", expiresAt: until)),
            member("p_3", "Luis", relationship: .sibling, invitation: Family.Invitation(id: "inv_2", expiresAt: Date(timeIntervalSince1970: 0))),
        ])
        let model = open(FakeFamilyRepository(family: family))
        await model.load()
        #expect(model.adults[1].status == .invited("Invitación enviada · vence el sábado 12 de diciembre"))
        #expect(model.adults[1].isInvited)
        #expect(model.adults[2].status == .noAccount, "Ya venció: se puede invitar de nuevo")
        #expect(!model.adults[2].isInvited)
        #expect(model.inviteHint?.hasPrefix("Luis") == true)
    }

    @Test func aloneThereIsNothingToLeave() async {
        let model = open(FakeFamilyRepository(family: Family(id: "f", members: [member("p_1", "Daniel", isMe: true, hasAccount: true)])))
        await model.load()
        #expect(!model.canLeave)
        await model.leave()
        #expect(model.notice == nil)
    }

    @Test func withoutFamilyItSaysSo() async {
        let model = open(FakeFamilyRepository(family: nil))
        await model.load()
        #expect(model.state == .empty)
    }

    @Test func aFailedLoadShowsTheErrorAndACancelledOneDoesNot() async {
        let repository = FakeFamilyRepository(failing: true)
        let model = open(repository)
        await model.load()
        #expect(model.state.error?.reason == .offline)

        let gated = GatedFamily()
        let cancelled = open(gated)
        let task = Task { await cancelled.load() }
        await gated.family.requested()
        task.cancel()
        await gated.family.fail(CancellationError())
        await task.value
        #expect(cancelled.state == .loading, "Irse de la pantalla no es «Sin conexión»; al volver se pide otra vez")
    }

    // MARK: - Recargar

    @Test func itReloadsWhenTheFamilyOrTheSessionChanges() {
        let model = open()
        let before = model.reloadKey
        changes.record()
        #expect(model.reloadKey != before)
        let again = model.reloadKey
        session.switchAccount()
        #expect(model.reloadKey != again)

        // Al salir de la cuenta, la pantalla se cierra.
        #expect(model.isSignedIn)
        session.isSignedIn = false
        #expect(!model.isSignedIn)
    }

    @Test func aResponseFromBeforeAChangeIsDropped() async {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        // Se agregó a alguien mientras tanto: lo que viene en camino ya está viejo.
        changes.record()
        await gated.family.answer(.sample)
        await load.value
        #expect(model.state == .loading)

        let fresh = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(.sample)
        await fresh.value
        #expect(model.state.value == .sample)
    }

    @Test func withAnotherAccountTheOldFamilyIsNotShownWhileTheNewOneArrives() async {
        let gated = GatedFamily()
        let model = open(gated)
        let first = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(.sample)
        await first.value
        #expect(model.adults.count == 2)

        session.switchAccount()
        let mine = Task { await model.load() }
        await gated.family.requested()
        #expect(model.state == .loading, "La familia de la otra cuenta no se ve mientras llega la nueva")
        #expect(model.adults.isEmpty)
        await gated.family.answer(Family(id: "f_2", members: [member("p_9", "Otra", isMe: true, hasAccount: true)]))
        await mine.value
        #expect(model.adults.map(\.name) == ["Otra"])
    }

    @Test func withoutSessionNothingIsAsked() async {
        session.isSignedIn = false
        let repository = FakeFamilyRepository()
        let model = open(repository)
        await model.load()
        #expect(await repository.familyRequests == 0)
        #expect(model.state == .loading)
    }

    @Test func aResponseFromAnotherSessionIsNotShown() async {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        session.switchAccount()
        await gated.family.answer(.sample)
        await load.value
        #expect(model.state == .loading)
        #expect(model.adults.isEmpty)

        // La de la sesión anterior llega cuando la nueva ya pidió la suya: no la pisa.
        let previous = Task { await model.load() }
        await gated.family.requested()
        session.switchAccount()
        let mine = Task { await model.load() }
        await gated.family.requested(2)
        await gated.family.answer(.sample)
        await previous.value
        #expect(model.state == .loading, "Era de la otra cuenta")
        await gated.family.answer(Family(id: "f_2", members: [member("p_9", "Otra", isMe: true, hasAccount: true)]))
        await mine.value
        #expect(model.adults.map(\.name) == ["Otra"])

        // Y lo que ya se veía de la sesión anterior no se muestra con la nueva.
        let other = open(FakeFamilyRepository())
        await other.load()
        #expect(!other.adults.isEmpty)
        session.switchAccount()
        #expect(other.state == .loading)
        #expect(other.adults.isEmpty)
    }

    // MARK: - Agregar y editar

    @Test func whatIsSavedOrRemovedShowsRightAway() async throws {
        let model = open()
        await model.load()
        let add = try #require(model.makeForm())
        add.name = "Tía Rosa"
        add.role = .adult
        add.relationship = .relative
        await add.save()
        #expect(model.adults.map(\.name) == ["Daniel Ramírez", "Ana Torres", "Tía Rosa"], "Un adulto va después de los adultos")
        #expect(model.children.map(\.name) == ["Mateo", "Emma"])

        let kid = try #require(model.makeForm())
        kid.name = "Leo"
        kid.birthDate = CalendarDay(year: 2020, month: 1, day: 1)
        await kid.save()
        #expect(model.children.map(\.name) == ["Mateo", "Emma", "Leo"])

        let edit = try #require(model.makeForm(for: "p_3"))
        edit.name = "Mateo Ramírez"
        await edit.save()
        #expect(model.children.first?.name == "Mateo Ramírez")

        let remove = try #require(model.makeForm(for: "p_4"))
        await remove.remove()
        #expect(!model.children.map(\.name).contains("Emma"))
        #expect(changes.version == 4, "Cada cambio avisa")
    }

    @Test func aFormFromAnotherSessionDoesNotTouchTheList() async throws {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(.sample)
        await load.value

        let form = try #require(model.makeForm(for: "p_3"))
        form.name = "Otro"
        let save = Task { await form.save() }
        await gated.update.requested()
        session.switchAccount()
        await gated.update.answer(member("p_3", "Otro", role: .child, relationship: .child))
        await save.value
        #expect(changes.version == 0)
        #expect(!form.isDone)
    }

    // MARK: - Invitar

    @Test func invitingSharesTheLinkOnceAndDoesNotKeepIt() async throws {
        let repository = FakeFamilyRepository()
        let model = open(repository)
        await model.load()
        await model.invite("p_2")

        let link = try #require(model.sharing)
        #expect(link.url.absoluteString == "https://somosamistad.org/familia/invitacion/token-1")
        #expect(link.name == "Ana Torres")
        #expect(link.message.hasPrefix("Ana: te invito a unir tu cuenta"))
        #expect(changes.version == 1)
        #expect(model.adults[1].isInvited)
        #expect(await repository.invitations == ["p_2"])

        // Con la hoja abierta, otro toque no crea otra invitación (ni otro enlace).
        await model.invite("p_2")
        #expect(await repository.invitations == ["p_2"])
        #expect(model.sharing == link)

        // Al cerrar la hoja, el enlace se suelta: no queda en ninguna propiedad del view model.
        model.shareClosed()
        #expect(model.sharing == nil)
        #expect(!Self.holds(model, link.url.absoluteString), "El enlace no se guarda")

        // Recargar no lo trae de vuelta: la API solo lo da al crearlo.
        await model.load()
        #expect(model.sharing == nil)
        #expect(!Self.holds(model, link.url.absoluteString))
    }

    /// Si algo dentro del view model (a cualquier profundidad) guarda ese texto. El repositorio no cuenta: es la API
    /// (el falso guarda lo que contestó con cada llave de idempotencia, como ella).
    private static func holds(_ value: Any, _ text: String, depth: Int = 0) -> Bool {
        guard depth < 8 else { return false }
        if let string = value as? String, string.contains(text) { return true }
        if let url = value as? URL, url.absoluteString.contains(text) { return true }
        return Mirror(reflecting: value).children.contains { $0.label != "repository" && holds($0.value, text, depth: depth + 1) }
    }

    @Test func reinvitingMakesANewLinkAndADoubleTapMakesOnlyOne() async {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(.sample)
        await load.value

        let first = Task { await model.invite("p_2") }
        await gated.invite.requested()
        #expect(model.adults[1].isBusy)
        // Un segundo toque mientras va el primero no crea otra.
        _ = Task { await model.invite("p_2") }
        await settle()
        #expect(await gated.calls.count("invite") == 1)
        let expires = nextWeek
        await gated.invite.answer(CreatedInvitation(
            invitation: Family.Invitation(id: "inv_1", expiresAt: expires),
            link: URL(string: "https://somosamistad.org/familia/invitacion/a")!
        ))
        await first.value
        #expect(!model.adults[1].isBusy)
        #expect(model.sharing?.url.lastPathComponent == "a")
        model.shareClosed()

        // «Volver a invitar»: otro enlace (la API cancela el anterior).
        let second = Task { await model.invite("p_2") }
        await gated.invite.requested()
        await gated.invite.answer(CreatedInvitation(
            invitation: Family.Invitation(id: "inv_2", expiresAt: expires),
            link: URL(string: "https://somosamistad.org/familia/invitacion/b")!
        ))
        await second.value
        #expect(model.sharing?.url.lastPathComponent == "b")
        #expect(model.state.value?.members[1].invitation?.id == "inv_2")
    }

    @Test func withSharingOffNobodyIsInvited() async {
        let repository = FakeFamilyRepository()
        let model = open(repository, sharing: { false })
        await model.load()
        #expect(model.adults.allSatisfy { !$0.canInvite })
        #expect(model.inviteHint == nil)
        await model.invite("p_2")
        #expect(model.sharing == nil)
        #expect(await repository.invitations.isEmpty)
    }

    @Test func aChildOrSomeoneWithAccountIsNotInvited() async {
        let repository = FakeFamilyRepository()
        let model = open(repository)
        await model.load()
        await model.invite("p_3")
        await model.invite("p_1")
        #expect(await repository.invitations.isEmpty)
    }

    @Test func whyAnInvitationCouldNotBeCreated() {
        #expect(FamilyViewModel.inviteFailure(MemberRejected(fields: [.person: "Solo se invita a un adulto; un hijo no tiene cuenta."]))
            == "Solo se invita a un adulto; un hijo no tiene cuenta.")
        #expect(FamilyViewModel.inviteFailure(AppError(.failed, code: "feature_disabled")) == "Invitar a la familia no está disponible por ahora.")
        #expect(FamilyViewModel.inviteFailure(AppError(.failed, code: "not_found")) == "Esa persona ya no está en tu familia.")
        #expect(FamilyViewModel.inviteFailure(AppError(.failed, code: "permission_denied")) == "Solo un adulto de la familia puede invitar.")
        #expect(FamilyViewModel.inviteFailure(AppError(.offline)) == AppError(.offline).message)
        #expect(FamilyViewModel.inviteFailure(AppError(.failed)) == "No pudimos crear la invitación. Inténtalo de nuevo.")
    }

    @Test func aFailedInvitationSaysWhy() async {
        let repository = FakeFamilyRepository()
        let model = open(repository)
        await model.load()
        await repository.setFailure(AppError(.failed, code: "feature_disabled"))
        await model.invite("p_2")
        #expect(model.sharing == nil)
        #expect(model.notice?.message == "Invitar a la familia no está disponible por ahora.")
        #expect(changes.version == 0)
    }

    @Test func anInvitationCreatedWithAnotherSessionIsNotShared() async {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(.sample)
        await load.value

        let invite = Task { await model.invite("p_2") }
        await gated.invite.requested()
        session.switchAccount()
        await gated.invite.answer(CreatedInvitation(
            invitation: Family.Invitation(id: "inv_1", expiresAt: nextWeek),
            link: URL(string: "https://somosamistad.org/familia/invitacion/x")!
        ))
        await invite.value
        #expect(model.sharing == nil, "El enlace es de la otra cuenta: no se comparte")
        #expect(changes.version == 0)
    }

    // MARK: - Cancelar la invitación

    @Test func cancellingAnInvitation() async {
        let invited = Family(id: "f", members: [
            member("p_1", "Daniel", relationship: .founder, isMe: true, hasAccount: true),
            member("p_2", "Ana", invitation: Family.Invitation(id: "inv_1", expiresAt: nextWeek)),
        ])
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(invited)
        await load.value
        #expect(model.adults[1].isInvited)

        let cancel = Task { await model.cancelInvitation("p_2") }
        await gated.cancel.requested()
        #expect(model.adults[1].isBusy)
        _ = Task { await model.cancelInvitation("p_2") }
        await settle()
        #expect(await gated.calls.count("cancel") == 1, "Un segundo toque no manda otra")
        await gated.cancel.answer(.cancelled)
        await cancel.value
        #expect(!model.adults[1].isInvited)
        #expect(model.adults[1].canInvite)
        #expect(changes.version == 1)

        // Ya se había usado: se dice, y se recarga (ahora tiene cuenta).
        let reload = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(invited)
        await reload.value
        let used = Task { await model.cancelInvitation("p_2") }
        await gated.cancel.requested()
        await gated.cancel.answer(.alreadyUsed("Esa invitación ya se usó; no se puede cancelar."))
        await used.value
        #expect(model.notice == FamilyViewModel.Notice(title: "Esa invitación ya se usó", message: "Esa invitación ya se usó; no se puede cancelar."))
        #expect(changes.version == 2)

        // Ya no está en mi familia: lo que se ve está viejo.
        model.notice = nil
        let gone = Task { await model.cancelInvitation("p_2") }
        await gated.cancel.requested()
        await gated.cancel.fail(AppError(.failed, code: "not_found"))
        await gone.value
        #expect(model.notice?.message == "Esa invitación ya no está en tu familia.")
        #expect(changes.version == 3)

        // Sin conexión: se dice, sin recargar.
        let offline = Task { await model.cancelInvitation("p_2") }
        await gated.cancel.requested()
        await gated.cancel.fail(AppError(.offline))
        await offline.value
        #expect(model.notice?.message == AppError(.offline).message)
        #expect(changes.version == 3)

        // Con otra sesión no se muestra nada.
        model.notice = nil
        let other = Task { await model.cancelInvitation("p_2") }
        await gated.cancel.requested()
        session.switchAccount()
        await gated.cancel.answer(.cancelled)
        await other.value
        #expect(model.notice == nil)
        #expect(changes.version == 3)
    }

    // MARK: - Salir

    @Test func leavingChangesWhoseRegistrationsAndTicketsTheyAre() async {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(.sample)
        await load.value

        let leave = Task { await model.leave() }
        await gated.leave.requested()
        #expect(model.isLeaving)
        #expect(!model.canLeave)
        _ = Task { await model.leave() }
        await settle()
        #expect(await gated.calls.count("leave") == 1, "Un segundo toque no manda otra")
        await gated.leave.answer(.left)
        await leave.value
        #expect(model.notice?.title == "Saliste de la familia")
        #expect(changes.version == 1)
        #expect(registrations.version == 1, "Mis registros, mis boletos y lo guardado sin señal se vuelven a pedir")
        #expect(model.state == .loading, "La familia de antes ya no se muestra")
    }

    @Test func theLastAdultCannotLeave() async {
        let repository = FakeFamilyRepository()
        await repository.setLeaveOutcome(.lastAdult("Eres el único adulto con cuenta en tu familia. Invita a otro adulto o quita a los demás miembros antes de salir."))
        let model = open(repository)
        await model.load()
        await model.leave()
        #expect(model.notice?.title == "Todavía no puedes salir")
        #expect(model.notice?.message.hasPrefix("Eres el único adulto con cuenta") == true)
        #expect(changes.version == 0)
        #expect(registrations.version == 0)
        #expect(model.state.value == .sample)
    }

    @Test func leavingWithAnotherSessionOrWithoutConnection() async {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.family.requested()
        await gated.family.answer(.sample)
        await load.value

        let offline = Task { await model.leave() }
        await gated.leave.requested()
        await gated.leave.fail(AppError(.offline))
        await offline.value
        #expect(model.notice?.message == AppError(.offline).message)
        model.notice = nil

        let other = Task { await model.leave() }
        await gated.leave.requested()
        session.switchAccount()
        await gated.leave.answer(.left)
        await other.value
        #expect(model.notice == nil)
        #expect(changes.version == 0)
        #expect(registrations.version == 0)
    }
}
