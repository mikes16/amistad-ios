import AmistadCore
import Foundation
import Testing
@testable import AccountFeature

private let today = CalendarDay(Sample.now)

@Suite("Cuenta: el formulario del perfil")
struct ProfileFormTests {
    private func form(name: String = "Ana", phone: String = "", birthDate: CalendarDay? = nil) -> ProfileForm {
        var form = ProfileForm()
        form.name = name
        form.phone = phone
        form.birthDate = birthDate
        return form
    }

    @Test func sameRulesAsTheAPI() {
        #expect(form().problems(today: today).isEmpty)
        #expect(form(name: "   ").problems(today: today) == [.name: "Escribe tu nombre."])
        #expect(form(name: String(repeating: "a", count: 201)).problems(today: today) == [.name: "El nombre es demasiado largo."])
        #expect(form(name: String(repeating: "a", count: 200)).problems(today: today).isEmpty)

        // La regla única de la API para un celular (`PhoneNumber`): también con puntos, que antes el perfil no aceptaba.
        for phone in ["8441234567", "+52 (844) 123-4567", " 844 123 4567 ", "844.123.4567"] {
            #expect(form(phone: phone).problems(today: today).isEmpty, "\(phone)")
        }
        for phone in ["123456", "844-ABC-1234", String(repeating: "1", count: 26), " 1234567 ", "1234567890123456", "844\t123\t4567", "52+8441234567"] {
            #expect(form(phone: phone).problems(today: today) == [.phone: "Escribe un celular válido (de 10 a 15 dígitos)."], "\(phone)")
        }

        #expect(form(birthDate: today).problems(today: today).isEmpty)
        #expect(form(birthDate: ProfileForm.earliestBirthDate).problems(today: today).isEmpty)
        let invalid = [.birthDate: "La fecha de nacimiento no es válida."] as [ProfileField: String]
        #expect(form(birthDate: CalendarDay(year: 2026, month: 12, day: 13)).problems(today: today) == invalid)
        #expect(form(birthDate: CalendarDay(year: 1899, month: 12, day: 31)).problems(today: today) == invalid)
    }

    @Test func aSavedPhoneThatBreaksTheRuleOnlyAsksToBeFixedWhenEdited() {
        // Uno corto, y uno con letras: los dos se guardaron antes de la regla única.
        for saved in ["8441234", "844 123 4567 cel"] {
            let me = Me(personId: "p", name: "Ana", email: nil, phone: saved, birthDate: nil)
            var edited = ProfileForm(me)
            edited.name = "Ana Torres"
            #expect(edited.problems(today: today).isEmpty, "\(saved): no impide guardar lo demás")
            #expect(edited.changes(from: me) == ProfileChanges(name: "Ana Torres"), "\(saved): ni se manda")
            edited.phone = "8441235"
            #expect(edited.problems(today: today) == [.phone: "Escribe un celular válido (de 10 a 15 dígitos)."])
            edited.phone = "844 123 4567"
            #expect(edited.problems(today: today).isEmpty)
        }
    }

    @Test func aSavedPhoneWithSpacesAroundIsNotAChangeIfNotTouched() {
        // Un celular heredado (de antes de que la API recortara al guardar) con espacios alrededor y que no cumple la
        // regla: sin tocarlo, el formulario no tiene cambios ni lo manda.
        let me = Me(personId: "p", name: "Ana", email: nil, phone: "  8441234  ", birthDate: nil)
        var form = ProfileForm(me)
        #expect(form.changes(from: me).isEmpty)
        #expect(form.problems(today: today).isEmpty)
        form.name = "Ana Torres"
        #expect(form.changes(from: me) == ProfileChanges(name: "Ana Torres"), "Solo el nombre")
    }

    @Test func changesAreOnlyWhatDiffers() {
        let me = Me.sample
        #expect(ProfileForm(me).changes(from: me).isEmpty)

        var edited = ProfileForm(me)
        edited.name = "  Ana Torres  "
        edited.phone = " 8441234567 "
        #expect(edited.changes(from: me) == ProfileChanges(name: "Ana Torres", phone: .set("8441234567")))

        var cleared = ProfileForm(Me.notStaff)
        cleared.phone = "  "
        cleared.birthDate = nil
        // Luis no tenía fecha: solo se borra el celular.
        #expect(cleared.changes(from: .notStaff) == ProfileChanges(phone: .clear))

        var noDate = ProfileForm(me)
        noDate.birthDate = nil
        #expect(noDate.changes(from: me) == ProfileChanges(birthDate: .clear))
    }

    @Test func withoutAccountEverythingWrittenIsAChange() {
        var form = form(name: "Ana", phone: "8441234567", birthDate: CalendarDay(year: 1990, month: 5, day: 14))
        #expect(form.changes(from: nil) == ProfileChanges(
            name: "Ana",
            phone: .set("8441234567"),
            birthDate: .set(CalendarDay(year: 1990, month: 5, day: 14))
        ))
    }
}

@MainActor
@Suite("Cuenta: completar perfil")
struct CompleteProfileViewModelTests {
    private func makeModel(
        me: Me = .nameless,
        signedIn: Bool = true,
        suggestedName: String? = nil,
        failing: Bool = false
    ) -> (CompleteProfileViewModel, FakeAccountRepository, FakeAccountSession) {
        let repository = FakeAccountRepository(me: me, failing: failing)
        let session = FakeAccountSession(isSignedIn: signedIn, suggestedName: suggestedName)
        let model = CompleteProfileViewModel(repository: repository, session: session, now: { Sample.now }, sleep: { _ in })
        return (model, repository, session)
    }

    @Test func anAccountWithoutNameMustCompleteItsProfile() async {
        let (model, _, _) = makeModel(suggestedName: "Ana Torres")
        #expect(!model.isRequired)

        await model.check()

        #expect(model.isRequired)
        #expect(model.form.name == "Ana Torres")
        #expect(model.email == "nuevo@example.org")
    }

    @Test func anAccountWithNameDoesNot() async {
        let (model, _, _) = makeModel(me: .sample)
        await model.check()
        #expect(!model.isRequired)
    }

    @Test func withoutSessionItDoesNotAsk() async {
        let (model, repository, _) = makeModel(signedIn: false)
        await model.check()
        #expect(!model.isRequired)
        #expect(await repository.requests == 0)
    }

    @Test func ifItCannotTellItDoesNotBlock() async {
        let (model, repository, _) = makeModel(failing: true)
        await model.check()
        #expect(!model.isRequired)
        // Lo intentó al entrar y unas veces más.
        #expect(await repository.requests == 5)
    }

    @Test func checkingAgainKeepsWhatWasWritten() async {
        let (model, _, _) = makeModel()
        await model.check()
        model.form.name = "Ana"
        await model.check()
        #expect(model.form.name == "Ana")
    }

    @Test func validatesBeforeSaving() async {
        let (model, repository, _) = makeModel()
        await model.check()

        model.form.phone = "abc"
        model.form.birthDate = CalendarDay(year: 2030, month: 1, day: 1)
        await model.save()

        #expect(model.problems == [
            .name: "Escribe tu nombre.",
            .phone: "Escribe un celular válido (de 10 a 15 dígitos).",
            .birthDate: "La fecha de nacimiento no es válida.",
        ])
        #expect(await repository.savedChanges.isEmpty)
        #expect(model.isRequired)
    }

    @Test func whatTheAPIRejectsGoesNextToItsFieldHereToo() async {
        let (model, repository, _) = makeModel()
        await model.check()
        await repository.setFailure(ProfileRejected(fields: [.name: "El nombre es demasiado largo."]))

        model.form.name = "Ana Torres"
        await model.save()

        #expect(model.problems == [.name: "El nombre es demasiado largo."])
        #expect(model.errorMessage == nil)
        #expect(model.isRequired)
    }

    @Test func savesNameAndOptionalData() async {
        let (model, repository, _) = makeModel()
        await model.check()

        model.form.name = " Ana Torres "
        model.form.phone = "8441234567"
        model.form.birthDate = CalendarDay(year: 1990, month: 5, day: 14)
        await model.save()

        #expect(await repository.savedChanges == [ProfileChanges(
            name: "Ana Torres",
            phone: .set("8441234567"),
            birthDate: .set(CalendarDay(year: 1990, month: 5, day: 14))
        )])
        #expect(model.problems.isEmpty)
        #expect(!model.isRequired)
        #expect(!model.isSaving)
    }

    @Test func onlyTheNameIsRequired() async {
        let (model, repository, _) = makeModel()
        await model.check()
        model.form.name = "Ana"
        await model.save()
        #expect(await repository.savedChanges == [ProfileChanges(name: "Ana")])
        #expect(!model.isRequired)
    }

    @Test func aFailedSaveKeepsTheScreen() async {
        let (model, repository, _) = makeModel()
        await model.check()
        await repository.setFailure(AppError(.offline))

        model.form.name = "Ana"
        await model.save()

        #expect(model.errorMessage == AppError(.offline).message)
        #expect(model.isRequired)
        #expect(model.form.name == "Ana")

        await repository.setFailure(AppError(.failed))
        await model.save()
        #expect(model.errorMessage == "No pudimos guardar tus datos. Inténtalo de nuevo.")
    }

    @Test func signingOutIsTheWayOut() async {
        let (model, _, session) = makeModel()
        await model.check()

        await model.signOut()

        #expect(session.calls == [.signOut])
        #expect(!model.isRequired)
        #expect(model.form == ProfileForm())
    }
}

@MainActor
@Suite("Cuenta: Mi cuenta")
struct AccountViewModelTests {
    private func makeModel(
        me: Me = .sample,
        deletion: AccountDeletion = .deleted
    ) -> (AccountViewModel, FakeAccountRepository, FakeAccountSession) {
        let repository = FakeAccountRepository(me: me, deletion: deletion)
        let session = FakeAccountSession(isSignedIn: true)
        return (AccountViewModel(repository: repository, session: session, now: { Sample.now }), repository, session)
    }

    @Test func loadsMyData() async {
        let (model, _, _) = makeModel()
        await model.load()
        #expect(model.state == .loaded(.sample))
        #expect(model.form == ProfileForm(.sample))
        #expect(model.email == "ana@example.org")
        #expect(!model.hasChanges)
        #expect(!model.canSave)
    }

    @Test func savesOnlyWhatChanged() async {
        let (model, repository, _) = makeModel()
        await model.load()

        model.form.name = "Ana L. Torres"
        #expect(model.hasChanges)
        await model.save()

        #expect(await repository.savedChanges == [ProfileChanges(name: "Ana L. Torres")])
        #expect(model.state.value?.name == "Ana L. Torres")
        #expect(model.didSave)
        #expect(!model.hasChanges)
    }

    @Test func clearsPhoneAndBirthDate() async {
        let (model, repository, _) = makeModel(me: Me(
            personId: "p", name: "Ana", email: nil, phone: "8441234567",
            birthDate: CalendarDay(year: 1990, month: 5, day: 14)
        ))
        await model.load()

        model.form.phone = ""
        model.form.birthDate = nil
        await model.save()

        #expect(await repository.savedChanges == [ProfileChanges(phone: .clear, birthDate: .clear)])
        #expect(model.state.value?.phone == nil)
        #expect(model.state.value?.birthDate == nil)
    }

    @Test func nothingToSaveSendsNothing() async {
        let (model, repository, _) = makeModel()
        await model.load()
        await model.save()
        #expect(await repository.savedChanges.isEmpty)
        #expect(!model.didSave)
    }

    @Test func invalidDataIsNotSent() async {
        let (model, repository, _) = makeModel()
        await model.load()
        model.form.name = ""
        await model.save()
        #expect(model.problems == [.name: "Escribe tu nombre."])
        #expect(await repository.savedChanges.isEmpty)

        model.discardChanges()
        #expect(model.form == ProfileForm(.sample))
        #expect(model.problems.isEmpty)
    }

    @Test func whatTheAPIRejectsGoesNextToItsField() async {
        let (model, repository, _) = makeModel()
        await model.load()
        await repository.setFailure(ProfileRejected(fields: [.phone: "Escribe un celular válido (de 10 a 15 dígitos)."]))

        model.form.phone = "8441234567"
        await model.save()

        #expect(model.problems == [.phone: "Escribe un celular válido (de 10 a 15 dígitos)."])
        #expect(model.errorMessage == nil, "No en una alerta")
        #expect(model.form.phone == "8441234567")
    }

    @Test func aFailedSaveKeepsWhatWasWritten() async {
        let (model, repository, _) = makeModel()
        await model.load()
        await repository.setFailure(AppError(.offline))

        model.form.name = "Ana Torres"
        await model.save()

        #expect(model.errorMessage == AppError(.offline).message)
        #expect(model.form.name == "Ana Torres")
        #expect(model.state.value == .sample)
    }

    @Test func reloadingKeepsWhatIsBeingEdited() async {
        let (model, _, _) = makeModel()
        await model.load()
        model.form.phone = "8441234567"
        await model.load()
        #expect(model.form.phone == "8441234567")
    }

    @Test func signsOut() async {
        let (model, _, session) = makeModel()
        await model.signOut()
        #expect(session.calls == [.signOut])
        #expect(!model.isSignedIn)
    }

    @Test func deletingEndsTheSession() async {
        let (model, repository, session) = makeModel()
        await model.load()

        await model.deleteAccount(confirmingWith: FakeAppleConfirmation())

        #expect(await repository.deleteRequests == 1)
        #expect(model.isDeleted)
        #expect(session.calls == [.endAfterDeletion])
        #expect(session.notice == .accountDeleted)
        #expect(model.deletionBlocked == nil)
    }

    @Test func deletingWithPlacesInUpcomingEventsExplainsWhatToDo() async {
        let (model, _, session) = makeModel(deletion: .blocked(registrations: 2, waitlistEntries: 1))
        await model.load()

        await model.deleteAccount(confirmingWith: FakeAppleConfirmation())

        #expect(!model.isDeleted)
        #expect(session.calls.isEmpty)
        #expect(session.isSignedIn)
        let blocked = model.deletionBlocked
        #expect(blocked?.title == "Todavía no puedes borrar tu cuenta")
        #expect(blocked?.message == "Tienes 2 registros y 1 lugar en lista de espera en eventos que no han terminado, tuyos o de tu familia. Cancela esos lugares, o espera a que pasen los eventos, y vuelve a intentarlo.")
    }

    @Test func blockedMessageCounts() {
        #expect(DeletionBlocked(registrations: 1, waitlistEntries: 0).message.hasPrefix("Tienes 1 registro en eventos"))
        #expect(DeletionBlocked(registrations: 0, waitlistEntries: 3).message.hasPrefix("Tienes 3 lugares en lista de espera en eventos"))
        #expect(DeletionBlocked(registrations: 0, waitlistEntries: 0).message.hasPrefix("Tienes lugares en eventos"))
    }

    @Test func aFailedDeletionKeepsTheAccount() async {
        let (model, repository, session) = makeModel()
        await model.load()
        await repository.setFailure(AppError(.offline))
        await model.deleteAccount(confirmingWith: FakeAppleConfirmation())
        #expect(model.errorMessage == AppError(.offline).message)
        #expect(!model.isDeleted)
        #expect(session.calls.isEmpty)

        await repository.setFailure(AppError(.failed))
        await model.deleteAccount(confirmingWith: FakeAppleConfirmation())
        #expect(model.errorMessage == "No pudimos borrar tu cuenta. Inténtalo de nuevo.")
    }
}
