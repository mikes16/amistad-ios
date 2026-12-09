@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

/// Un registro de mi familia, de un evento que no ha terminado, para revisar antes de borrar.
private func registration(_ id: String, holdsPlaces: Bool = true, people: Set<String>) -> DeletionCheck.Registration {
    DeletionCheck.Registration(id: id, holdsPlaces: holdsPlaces, peopleWithPlace: people)
}

@Suite("Cuenta: qué impide borrar, antes de pedirle nada a Apple")
struct DeletionCheckTests {
    @Test func onlyWhatTheAPIAlsoCounts() {
        // Ana (`p_1`) con otro adulto con cuenta: cuentan solo los registros donde ella tiene lugar.
        let withOtherAdult = DeletionCheck(personId: "p_1", othersHaveAccount: [true, false], registrations: [
            registration("r_mio", people: ["p_1", "p_2"]),
            registration("r_de_otro", people: ["p_2"]),
            registration("r_cancelado", holdsPlaces: false, people: ["p_1"]),
        ])
        #expect(!withOtherAdult.isLastAccountHolder)
        #expect(withOtherAdult.blockingRegistrations == 1)

        // La última adulta con cuenta de una familia con hijos: cuentan todos los que ocupan lugar.
        let lastHolder = DeletionCheck(personId: "p_1", othersHaveAccount: [false, false], registrations: [
            registration("r_hijos", people: ["p_3"]),
            registration("r_mio", people: ["p_1"]),
            registration("r_vencido", holdsPlaces: false, people: ["p_3"]),
        ])
        #expect(lastHolder.isLastAccountHolder)
        #expect(lastHolder.blockingRegistrations == 2)

        // Sola en su familia: no es «la última», solo cuenta lo suyo.
        let alone = DeletionCheck(personId: "p_1", othersHaveAccount: [], registrations: [registration("r_x", people: ["p_9"])])
        #expect(!alone.isLastAccountHolder)
        #expect(alone.blockingRegistrations == 0)
    }

    @Test func aRegistrationHoldsPlacesOnlyInForceAndWithItsEventStanding() throws {
        func check(status: String, cancelled: Bool, active: Bool = true) throws -> DeletionCheck {
            let json = """
            {"data":{"me":{"personId":"p_1","family":null},"registrations":[{"id":"r_1","status":"\(status)",\
            "event":{"cancelled":\(cancelled)},"attendees":[{"personId":"p_1","active":\(active)}]}]}}
            """
            return try GraphQLClient.decode(AccountDeletionCheckResponse.self, from: Data(json.utf8), status: 200).toDomain()
        }
        for status in ["pending_payment", "confirmed", "waitlisted"] {
            #expect(try check(status: status, cancelled: false).blockingRegistrations == 1, "\(status)")
            #expect(try check(status: status, cancelled: true).blockingRegistrations == 0, "\(status), evento cancelado")
        }
        for status in ["cancelled", "expired", "algo_nuevo"] {
            #expect(try check(status: status, cancelled: false).blockingRegistrations == 0, "\(status)")
        }
        #expect(try check(status: "confirmed", cancelled: false, active: false).blockingRegistrations == 0, "Ya no tengo lugar en él")
    }
}

@MainActor
@Suite("Cuenta: borrar la cuenta con Apple")
struct AppleDeletionTests {
    private let code = AppleAuthorizationCode("c0de.apple.1")

    private func makeModel(
        linked: Set<SignInProvider> = [.apple, .google],
        deletion: AccountDeletion = .deleted,
        check: DeletionCheck? = nil
    ) -> (AccountViewModel, FakeAccountRepository, FakeAccountSession) {
        let repository = FakeAccountRepository(deletion: deletion, check: check)
        let session = FakeAccountSession(isSignedIn: true, linkedProviders: linked)
        return (AccountViewModel(repository: repository, session: session, now: { Sample.now }), repository, session)
    }

    /// Nada de lo que guarda el view model trae el código (ni siquiera envuelto).
    private func keepsNoCode(_ model: AccountViewModel) {
        for child in Mirror(reflecting: model).children {
            let text = String(describing: child.value)
            #expect(!text.contains("c0de") && !text.contains("AppleAuthorizationCode"), "\(child.label ?? "?")")
        }
    }

    @Test func aGoogleOnlyAccountDeletesAsAlwaysWithoutApple() async {
        let (model, repository, session) = makeModel(linked: [.google])
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
        await model.load()
        #expect(!model.deletionAsksApple)
        #expect(!model.deletionMessage.contains("Apple"))

        await model.deleteAccount(confirmingWith: apple)

        #expect(apple.requests == 0, "No se le pide nada a Apple")
        #expect(await repository.checkRequests == 0)
        #expect(await repository.deletedWith == [nil])
        #expect(session.notice == .accountDeleted)
    }

    @Test func withAppleAmongItsIdentitiesItConfirmsAndSendsTheCodeOnce() async {
        // Entró con Google esta vez, pero la cuenta también tiene Apple.
        let (model, repository, session) = makeModel(linked: [.google, .apple])
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
        await model.load()
        #expect(model.deletionAsksApple)
        #expect(model.deletionMessage.hasSuffix("No se puede deshacer. Te pediremos confirmar con Apple."))

        await model.deleteAccount(confirmingWith: apple)

        #expect(await repository.checkRequests == 1, "Antes de pedirle a Apple, se revisa que se pueda")
        #expect(apple.requests == 1)
        #expect(await repository.deletedWith == [code], "El código va una vez, en `deleteMe`")
        #expect(model.isDeleted)
        #expect(session.notice == .accountDeleted)
        keepsNoCode(model)
    }

    @Test func aFailedDeletionNeverReusesTheCode() async {
        let (model, repository, _) = makeModel()
        let second = AppleAuthorizationCode("c0de.apple.2")
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"), .authorized(second, user: "apple.ana"))
        await model.load()
        await repository.setFailure(AppError(.offline))

        await model.deleteAccount(confirmingWith: apple)
        #expect(model.errorMessage == AppError(.offline).message)
        #expect(!model.isDeleted)
        keepsNoCode(model)

        await repository.setFailure(nil)
        await model.deleteAccount(confirmingWith: apple)
        #expect(apple.requests == 2, "Otro intento pide otra confirmación")
        #expect(await repository.deletedWith == [code, second])
        #expect(model.isDeleted)
    }

    @Test func closingTheAppleSheetDeletesNothingAndCanBeTriedAgain() async {
        let (model, repository, session) = makeModel()
        let apple = FakeAppleConfirmation(.cancelled, .authorized(code, user: "apple.ana"))
        await model.load()

        await model.deleteAccount(confirmingWith: apple)

        #expect(await repository.deleteRequests == 0)
        #expect(model.errorMessage == nil, "Cancelar no es un error")
        #expect(model.appleProblem == nil)
        #expect(!model.isDeleting)
        #expect(session.isSignedIn)

        await model.deleteAccount(confirmingWith: apple)
        #expect(await repository.deletedWith == [code])
        #expect(model.isDeleted)
    }

    @Test func whenAppleFailsItSaysSoAndOffersToDeleteAnyway() async {
        let (model, repository, session) = makeModel()
        await model.load()
        await model.deleteWithoutApple()
        #expect(await repository.deleteRequests == 0, "Sin que Apple haya fallado, no se ofrece")

        await model.deleteAccount(confirmingWith: FakeAppleConfirmation(.failed))

        #expect(model.appleProblem?.title == "No pudimos confirmar con Apple")
        #expect(model.appleProblem?.message == "Puedes intentarlo de nuevo más tarde, o borrar tu cuenta de todos modos. Si la borras así, quita después el acceso en Ajustes → [tu nombre] → Inicio de sesión y seguridad → Iniciar sesión con Apple.")
        #expect(await repository.deleteRequests == 0, "Todavía no se borra")

        await model.deleteWithoutApple()

        #expect(await repository.deletedWith == [nil])
        #expect(model.isDeleted)
        #expect(session.notice == .accountDeletedAppleAccessRemains)
        #expect(session.notice?.title == "Tu cuenta se borró")
        #expect(session.notice?.message == "Tu perfil y tus datos de contacto ya no están en Amistad. Para quitarle a la app el acceso a tu Apple ID, ve a Ajustes → [tu nombre] → Inicio de sesión y seguridad → Iniciar sesión con Apple.")
    }

    @Test func deletingAnywayIsOfferedOnceAndOnlyToThatSession() async {
        let (model, repository, session) = makeModel()
        await model.load()
        await model.deleteAccount(confirmingWith: FakeAppleConfirmation(.failed))
        session.switchAccount()
        await model.load()

        await model.deleteWithoutApple()

        #expect(await repository.deleteRequests == 0, "La otra cuenta no borra sin su propia confirmación")
    }

    @Test func withPlacesInUpcomingEventsAppleIsNotAskedInVain() async {
        let check = DeletionCheck(personId: "me_1", othersHaveAccount: [true], registrations: [
            registration("r_1", people: ["me_1"]),
        ])
        let (model, repository, session) = makeModel(check: check)
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
        await model.load()

        await model.deleteAccount(confirmingWith: apple)

        #expect(apple.requests == 0, "No se le pide confirmar con Apple en balde")
        #expect(await repository.deleteRequests == 0)
        #expect(model.deletionBlocked?.message == "Tienes 1 registro en eventos que no han terminado, tuyos o de tu familia. Cancela esos lugares, o espera a que pasen los eventos, y vuelve a intentarlo.")
        #expect(session.isSignedIn)
    }

    @Test func whatTheCheckCannotSeeTheAPIStillSays() async {
        // Un lugar en lista de espera, o un registro de otra familia: la revisión no lo ve; la API sí, después de Apple.
        let (model, repository, _) = makeModel(deletion: .blocked(registrations: 0, waitlistEntries: 1))
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
        await model.load()

        await model.deleteAccount(confirmingWith: apple)

        #expect(apple.requests == 1)
        #expect(await repository.deletedWith == [code])
        #expect(model.deletionBlocked == DeletionBlocked(registrations: 0, waitlistEntries: 1))
        #expect(!model.isDeleted)
    }

    @Test func aFailedCheckDoesNotAskApple() async {
        let (model, repository, _) = makeModel()
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
        await model.load()
        await repository.setCheckFailure(AppError(.offline))

        await model.deleteAccount(confirmingWith: apple)

        #expect(apple.requests == 0)
        #expect(await repository.deleteRequests == 0)
        #expect(model.errorMessage == AppError(.offline).message)
    }

    @Test func anotherAppleIDIsLikeAppleFailing() async {
        // El Apple ID del teléfono no es el de la cuenta (un iPad de la familia; entró con Google en un teléfono ajeno):
        // ese código revocaría la autorización de otra persona. No se manda.
        let (model, repository, session) = makeModel()
        await model.load()

        await model.deleteAccount(confirmingWith: FakeAppleConfirmation(.authorized(code, user: "apple.otra-persona")))

        #expect(await repository.deleteRequests == 0, "El código de otro Apple ID no se manda")
        #expect(model.appleProblem?.reason == .otherAppleID)
        #expect(model.appleProblem?.title == "Ese no es el Apple ID de tu cuenta")
        #expect(model.appleProblem?.message == "Confirmaste con un Apple ID que no es el de tu cuenta. Puedes intentarlo con el de tu cuenta, o borrarla de todos modos. Si la borras así, quita después el acceso en Ajustes → [tu nombre] → Inicio de sesión y seguridad → Iniciar sesión con Apple.")

        await model.deleteWithoutApple()
        #expect(await repository.deletedWith == [nil])
        #expect(session.notice == .accountDeletedAppleAccessRemains)
    }

    @Test func withoutTheAccountsAppleIDInTheSessionTheCodeIsNotSentEither() async {
        // La sesión dice que hay Apple (`app_metadata`) pero no trae su identidad: no se puede saber quién confirmó.
        let repository = FakeAccountRepository()
        let session = FakeAccountSession(isSignedIn: true, linkedProviders: [.apple], appleUserIds: [])
        let model = AccountViewModel(repository: repository, session: session, now: { Sample.now })
        await model.load()

        await model.deleteAccount(confirmingWith: FakeAppleConfirmation(.authorized(code, user: "apple.ana")))

        #expect(await repository.deleteRequests == 0)
        #expect(model.appleProblem?.reason == .otherAppleID)
    }

    @Test func aCheckThatFailsForAnotherReasonDoesNotStopTheDeletion() async {
        // La revisión es un ahorro, no un requisito: si falla por algo que no es la conexión ni la sesión, se sigue y la
        // API decide.
        for failure in [AppError(.failed, code: "internal_error"), AppError(.failed)] {
            let (model, repository, _) = makeModel()
            let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
            await model.load()
            await repository.setCheckFailure(failure)

            await model.deleteAccount(confirmingWith: apple)

            #expect(apple.requests == 1, "\(failure)")
            #expect(await repository.deletedWith == [code])
            #expect(model.errorMessage == nil)
            #expect(model.isDeleted)
        }
        // Sin sesión comprobada, como sin conexión: se dice y no se pide nada a Apple.
        let (model, repository, _) = makeModel()
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
        await model.load()
        await repository.setCheckFailure(AppError(.sessionUnverified, code: "unauthenticated"))
        await model.deleteAccount(confirmingWith: apple)
        #expect(apple.requests == 0)
        #expect(model.errorMessage == AppError(.sessionUnverified).message)
    }

    @Test func aDoubleTapAsksAppleOnceAndSendsOneCode() async {
        let (model, repository, _) = makeModel()
        let apple = HeldAppleConfirmation()
        await model.load()

        let first = Task { await model.deleteAccount(confirmingWith: apple) }
        await apple.answers.requested()
        #expect(model.isDeleting)
        // El segundo toque, con la hoja de Apple abierta: no pide otra confirmación ni manda nada.
        await model.deleteAccount(confirmingWith: apple)
        await apple.answers.answer(.authorized(code, user: "apple.ana"))
        await first.value

        #expect(apple.requests == 1)
        #expect(await repository.deletedWith == [code])
    }

    @Test func deletingAnywayIsDoneOnce() async {
        // La API se niega (un lugar en lista de espera que la revisión no ve): «Borrar de todos modos» ya se usó; tocarlo
        // otra vez no manda otro `deleteMe` sin confirmar.
        let (model, repository, _) = makeModel(deletion: .blocked(registrations: 0, waitlistEntries: 1))
        await model.load()
        await model.deleteAccount(confirmingWith: FakeAppleConfirmation(.failed))

        await model.deleteWithoutApple()
        await model.deleteWithoutApple()

        #expect(await repository.deletedWith == [nil])
        #expect(model.deletionBlocked == DeletionBlocked(registrations: 0, waitlistEntries: 1))
    }

    @Test func aConfirmationThatEndsWithAnotherSessionSendsNothing() async {
        let (model, repository, session) = makeModel()
        let apple = FakeAppleConfirmation(.authorized(code, user: "apple.ana"))
        apple.whileConfirming = { session.switchAccount() }
        await model.load()

        await model.deleteAccount(confirmingWith: apple)

        #expect(await repository.deleteRequests == 0, "El código de A no borra la cuenta de B")
        #expect(!model.isDeleted)
        #expect(session.isSignedIn)
    }
}
