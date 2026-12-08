import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import FamilyFeature

@MainActor
@Suite("Familia: agregar, editar y quitar")
struct MemberFormTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = FamilyChangeCounter()
    private let mateo = member("p_3", "Mateo", role: .child, relationship: .child, birthDate: CalendarDay(year: 2017, month: 3, day: 12))

    private func form(
        _ member: Family.Member? = nil,
        repository: any FamilyRepository = FakeFamilyRepository(),
        upcoming: (any UpcomingRegistrationsRepository)? = nil,
        saved: @escaping @MainActor (Family.Member) -> Void = { _ in },
        removed: @escaping @MainActor (String) -> Void = { _ in }
    ) -> MemberFormViewModel {
        MemberFormViewModel(
            member: member,
            repository: repository,
            session: session,
            changes: changes,
            upcoming: upcoming,
            now: december8,
            saved: saved,
            removed: removed
        )
    }

    // MARK: - Revisar aquí

    @Test func theRulesOfTheAPIWithItsTexts() {
        let today = CalendarDay(year: 2026, month: 12, day: 8)
        func problems(_ name: String = "Ana", role: FamilyMember.Role = .adult, relationship: FamilyMember.Relationship = .spouse, birthDate: CalendarDay? = nil) -> [MemberField: String] {
            MemberFormViewModel.problems(name: name, role: role, relationship: relationship, birthDate: birthDate, today: today)
        }
        #expect(problems() == [:])
        #expect(problems("   ") == [.name: "Escribe el nombre."])
        #expect(problems(String(repeating: "a", count: 200)) == [:])
        #expect(problems(String(repeating: "a", count: 201)) == [.name: "El nombre es demasiado largo."])
        // Como JavaScript: un emoji cuenta dos.
        #expect(problems(String(repeating: "a", count: 199) + "🙂") == [.name: "El nombre es demasiado largo."])
        #expect(problems("  Ana  ") == [:], "Sin espacios a los lados")
        #expect(problems(role: .unknown) == [.role: "Elige adulto o hijo."])
        #expect(problems(relationship: .founder) == [.relationship: "Elige el parentesco."])
        #expect(problems(relationship: .unknown) == [.relationship: "Elige el parentesco."])
        #expect(problems(role: .child, relationship: .child) == [.birthDate: "La fecha de nacimiento es obligatoria para un hijo."])
        #expect(problems(role: .child, relationship: .child, birthDate: today) == [:], "Hoy sí")
        #expect(problems(birthDate: CalendarDay(year: 2026, month: 12, day: 9)) == [.birthDate: "La fecha de nacimiento no es válida."])
        #expect(problems(birthDate: CalendarDay(year: 1900, month: 1, day: 1)) == [:])
        #expect(problems(birthDate: CalendarDay(year: 1899, month: 12, day: 31)) == [.birthDate: "La fecha de nacimiento no es válida."])
    }

    @Test func nothingIsSentWhileSomethingIsWrongAndEachFieldClearsItsOwn() async {
        let repository = FakeFamilyRepository()
        let model = form(repository: repository)
        #expect(model.title == "Agregar a alguien")
        #expect(model.saveTitle == "Agregar")
        #expect(model.role == .child, "Al agregar, lo más común: un hijo")
        #expect(model.needsBirthDate)

        await model.save()
        #expect(model.problems == [.name: "Escribe el nombre.", .birthDate: "La fecha de nacimiento es obligatoria para un hijo."])
        #expect(await repository.added.isEmpty)

        model.name = "Mateo"
        #expect(model.problems[.name] == nil)
        #expect(model.problems[.birthDate] != nil)
        model.role = .adult
        #expect(model.problems[.birthDate] == nil, "De adulto, la fecha ya no es obligatoria")

        // Al elegir la fecha, se quita su aviso.
        model.role = .child
        await model.save()
        #expect(model.problems[.birthDate] != nil)
        model.birthDate = CalendarDay(year: 2020, month: 1, day: 1)
        #expect(model.problems[.birthDate] == nil)
    }

    // MARK: - Agregar

    @Test func addingSendsTheTrimmedNameAndReportsTheNewMember() async {
        let repository = FakeFamilyRepository()
        var saved: [Family.Member] = []
        let model = form(repository: repository, saved: { saved.append($0) })
        model.name = "  Leo Ramírez "
        model.birthDate = CalendarDay(year: 2020, month: 1, day: 1)
        await model.save()

        #expect(await repository.added == [NewMember(name: "Leo Ramírez", role: .child, relationship: .child, birthDate: CalendarDay(year: 2020, month: 1, day: 1))])
        #expect(saved.map(\.name) == ["Leo Ramírez"])
        #expect(model.isDone)
        #expect(changes.version == 1)
        #expect(!model.canSave, "Ya se guardó: otro toque no manda otra")
        await model.save()
        #expect(await repository.added.count == 1)
    }

    @Test func whatTheAPIRejectsShowsByItsField() async {
        let gated = GatedFamily()
        let model = form(repository: gated)
        model.name = "Ana"
        model.role = .adult
        model.relationship = .spouse
        let save = Task { await model.save() }
        await gated.add.requested()
        #expect(model.isSaving)
        #expect(!model.canSave, "Un segundo toque no manda otra")
        await gated.add.fail(MemberRejected(fields: [
            .name: "El nombre es demasiado largo.",
            .birthDate: "La fecha de nacimiento no es válida.",
            .relationship: "Ese parentesco es solo de quien creó la familia.",
            .role: "Elige adulto o hijo.",
        ]))
        await save.value
        #expect(model.problems == [
            .name: "El nombre es demasiado largo.",
            .birthDate: "La fecha de nacimiento no es válida.",
            .relationship: "Ese parentesco es solo de quien creó la familia.",
            .role: "Elige adulto o hijo.",
        ])
        #expect(model.problem == nil)
        #expect(!model.isDone)
        #expect(changes.version == 0)

        // Lo que es de la persona entera va arriba.
        let again = Task { await model.save() }
        await gated.add.requested()
        await gated.add.fail(MemberRejected(fields: [.person: "Para cambiar tus datos usa tu perfil."]))
        await again.value
        #expect(model.problem == "Para cambiar tus datos usa tu perfil.")
    }

    @Test func otherFailuresSayWhatHappened() async {
        let gated = GatedFamily()
        let model = form(repository: gated)
        model.name = "Ana"
        model.role = .adult

        for (error, text) in [
            (AppError(.offline), AppError(.offline).message),
            (AppError(.failed), "No pudimos agregar a esta persona. Inténtalo de nuevo."),
            (AppError(.failed, code: "not_found"), "Tu cuenta todavía no tiene familia."),
            (AppError(.failed, code: "permission_denied"), "Solo un adulto de la familia puede cambiarla."),
        ] {
            let save = Task { await model.save() }
            await gated.add.requested()
            await gated.add.fail(error)
            await save.value
            #expect(model.problem == text)
        }

        let edit = form(mateo, repository: gated)
        edit.name = "Mateo R."
        let save = Task { await edit.save() }
        await gated.update.requested()
        await gated.update.fail(AppError(.failed, code: "not_found"))
        await save.value
        #expect(edit.problem == "Esa persona ya no está en tu familia.")
    }

    @Test func aMemberAddedWithAnotherSessionIsNotReported() async {
        let gated = GatedFamily()
        var saved = 0
        let model = form(repository: gated, saved: { _ in saved += 1 })
        model.name = "Leo"
        model.birthDate = CalendarDay(year: 2020, month: 1, day: 1)
        let save = Task { await model.save() }
        await gated.add.requested()
        session.switchAccount()
        await gated.add.answer(member("p_9", "Leo", role: .child, relationship: .child))
        await save.value
        #expect(saved == 0)
        #expect(changes.version == 0)
        #expect(!model.isDone)
        #expect(model.sessionChanged)
        #expect(!model.canSave)

        // Y si falla con otra sesión, tampoco se dice nada.
        let other = form(repository: gated)
        other.name = "Leo"
        other.birthDate = CalendarDay(year: 2020, month: 1, day: 1)
        let failing = Task { await other.save() }
        await gated.add.requested()
        session.isSignedIn = false
        await gated.add.fail(AppError(.offline))
        await failing.value
        #expect(other.problem == nil)
    }

    // MARK: - Editar

    @Test func editingSendsOnlyWhatChanged() async {
        let repository = FakeFamilyRepository()
        let model = form(mateo, repository: repository)
        #expect(model.title == "Editar a Mateo")
        #expect(model.saveTitle == "Guardar")
        #expect(!model.hasChanges)
        #expect(!model.canSave, "Sin cambios no hay nada que guardar")

        model.name = " Mateo Ramírez "
        model.birthDate = CalendarDay(year: 2017, month: 3, day: 13)
        await model.save()
        let updates = await repository.updates
        #expect(updates.map(\.personId) == ["p_3"])
        #expect(updates.first?.changes == MemberChanges(name: "Mateo Ramírez", birthDate: .set(CalendarDay(year: 2017, month: 3, day: 13))))
        #expect(model.isDone)
    }

    @Test func anAdultsDateCanBeClearedButNotAChilds() async {
        let ana = member("p_2", "Ana Torres", birthDate: CalendarDay(year: 1990, month: 5, day: 4))
        let repository = FakeFamilyRepository()
        let model = form(ana, repository: repository)
        model.birthDate = nil
        #expect(model.changesToSend == MemberChanges(birthDate: .clear))
        await model.save()
        #expect(await repository.updates.first?.changes == MemberChanges(birthDate: .clear))

        let kid = form(mateo, repository: repository)
        kid.birthDate = nil
        await kid.save()
        #expect(kid.problems[.birthDate] == "La fecha de nacimiento es obligatoria para un hijo.")
        #expect(await repository.updates.count == 1)
    }

    @Test func whatTheAppDoesNotKnowAndWasNotTouchedIsNotSent() async {
        let odd = member("p_7", "Sofía", role: .unknown, relationship: .unknown)
        let repository = FakeFamilyRepository(family: Family(id: "f", members: [odd]))
        let model = form(odd, repository: repository)
        model.name = "Sofía R."
        #expect(model.changesToSend == MemberChanges(name: "Sofía R."))
        await model.save()
        #expect(model.problems == [:], "Lo que no se tocó no se revisa")
        #expect(await repository.updates.first?.changes == MemberChanges(name: "Sofía R."))
    }

    // MARK: - Quitar

    @Test func removing() async {
        let repository = FakeFamilyRepository()
        var removed: [String] = []
        let model = form(mateo, repository: repository, removed: { removed.append($0) })
        #expect(model.canRemove)
        #expect(!form(repository: repository).canRemove, "Al agregar no hay a quién quitar")
        await model.remove()
        #expect(removed == ["p_3"])
        #expect(model.isDone)
        #expect(changes.version == 1)
        #expect(await repository.removals == ["p_3"])
        await model.remove()
        #expect(await repository.removals.count == 1, "Ya se quitó")
    }

    @Test func activePlacesSayWhichEventsAndLeadToThem() async {
        let repository = FakeFamilyRepository()
        await repository.setActivePlaces(
            ActivePlaces(message: "Esa persona tiene lugar en eventos próximos. Cancela su lugar antes de quitarla de la familia.",
                         registrationIds: ["r_1", "r_9"], waitlistEntryIds: ["w_1", "w_2"]),
            of: "p_3"
        )
        let names = FixedUpcomingRegistrations([upcoming("r_1", event: "Obra de Navidad"), upcoming("r_2", event: "Congreso")])
        var removed = 0
        let model = form(mateo, repository: repository, upcoming: names, removed: { _ in removed += 1 })
        await model.remove()

        let blocked = model.blocked
        #expect(blocked?.message == "Esa persona tiene lugar en eventos próximos. Cancela su lugar antes de quitarla de la familia.")
        #expect(blocked?.places == [
            .init(id: "r_1", title: "Obra de Navidad", target: .registration("r_1")),
            .init(id: "r_9", title: "Un registro", target: .registration("r_9")),
            .init(id: "waitlist", title: "2 lugares en lista de espera", target: .myEvents),
        ])
        #expect(removed == 0)
        #expect(!model.isDone)
        #expect(changes.version == 0)
    }

    @Test func withoutTheEventNamesItStillLeadsToTheRegistrations() async {
        let repository = FakeFamilyRepository()
        await repository.setActivePlaces(ActivePlaces(message: "", registrationIds: ["r_1"], waitlistEntryIds: ["w_1"]), of: "p_3")
        let failing = FixedUpcomingRegistrations()
        await failing.setFailure(AppError(.offline))
        let model = form(mateo, repository: repository, upcoming: failing)
        await model.remove()
        #expect(model.blocked?.message == "Esa persona tiene lugar en eventos próximos. Cancela su lugar antes de quitarla de la familia.")
        #expect(model.blocked?.places == [
            .init(id: "r_1", title: "Un registro", target: .registration("r_1")),
            .init(id: "waitlist", title: "1 lugar en lista de espera", target: .myEvents),
        ])

        // Solo lista de espera: no hace falta pedir mis registros.
        let waiting = FakeFamilyRepository()
        await waiting.setActivePlaces(ActivePlaces(message: "x", registrationIds: [], waitlistEntryIds: ["w_1"]), of: "p_3")
        let names = FixedUpcomingRegistrations()
        await form(mateo, repository: waiting, upcoming: names).remove()
        #expect(await names.requests == 0)
    }

    @Test func removingWithAnotherSessionAtEachWait() async {
        // Cambia mientras espera a la API.
        let gated = GatedFamily()
        var removed = 0
        let model = form(mateo, repository: gated, removed: { _ in removed += 1 })
        let remove = Task { await model.remove() }
        await gated.remove.requested()
        #expect(model.isRemoving)
        #expect(!model.canRemove)
        #expect(!model.canSave)
        session.switchAccount()
        await gated.remove.answer(.removed)
        await remove.value
        #expect(removed == 0)
        #expect(changes.version == 0)

        // Cambia mientras espera a la API y la API dice que tiene lugares: ni se piden los nombres.
        let counted = FixedUpcomingRegistrations([upcoming("r_1", event: "Obra")])
        let early = form(mateo, repository: gated, upcoming: counted)
        let refused = Task { await early.remove() }
        await gated.remove.requested()
        session.switchAccount()
        await gated.remove.answer(.blocked(ActivePlaces(message: "x", registrationIds: ["r_1"], waitlistEntryIds: [])))
        await refused.value
        #expect(early.blocked == nil)
        #expect(await counted.requests == 0, "Mis registros no se piden con otra sesión")

        // Cambia mientras se buscan los nombres de los eventos.
        let names = GatedUpcoming()
        let other = form(mateo, repository: gated, upcoming: names)
        let blocked = Task { await other.remove() }
        await gated.remove.requested()
        await gated.remove.answer(.blocked(ActivePlaces(message: "x", registrationIds: ["r_1"], waitlistEntryIds: [])))
        await names.registrations.requested()
        session.switchAccount()
        await names.registrations.answer([upcoming("r_1", event: "Obra")])
        await blocked.value
        #expect(other.blocked == nil)
    }

    @Test func removingSomeoneWhoIsNoLongerThere() async {
        let gated = GatedFamily()
        let model = form(mateo, repository: gated)
        let remove = Task { await model.remove() }
        await gated.remove.requested()
        await gated.remove.fail(AppError(.failed, code: "not_found"))
        await remove.value
        #expect(model.problem == "Esa persona ya no está en tu familia.")
        #expect(changes.version == 1, "Lo que se ve está viejo: se recarga")

        let offline = Task { await model.remove() }
        await gated.remove.requested()
        await gated.remove.fail(AppError(.offline))
        await offline.value
        #expect(model.problem == AppError(.offline).message)
        #expect(changes.version == 1)

        let rejected = Task { await model.remove() }
        await gated.remove.requested()
        await gated.remove.fail(MemberRejected(fields: [.person: "Esa persona tiene cuenta: solo ella puede cambiar sus datos o salir de la familia."]))
        await rejected.value
        #expect(model.problem == "Esa persona tiene cuenta: solo ella puede cambiar sus datos o salir de la familia.")
    }
}
