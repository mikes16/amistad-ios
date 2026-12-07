import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

/// D: una respuesta pedida con la sesión A que llega cuando ya es la sesión B se descarta.
@MainActor
@Suite("Cuenta: cambiar de sesión con una respuesta en camino")
struct SessionChangeTests {
    @Test func completeProfileDiscardsTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = CompleteProfileViewModel(repository: repository, session: session, sleep: { _ in })

        let checking = Task { await model.check() }
        await repository.meAnswers.requested()
        session.switchAccount()
        await repository.meAnswers.answer(.nameless)
        await checking.value

        // A no tenía nombre, pero B no tiene por qué completar el perfil de A.
        #expect(!model.isRequired)
        #expect(model.email == nil)
        #expect(model.form == ProfileForm())

        let checkingB = Task { await model.check() }
        await repository.meAnswers.requested()
        await repository.meAnswers.answer(.sample)
        await checkingB.value
        #expect(!model.isRequired)
        #expect(model.email == "ana@example.org")
    }

    @Test func completeProfileDiscardsASaveFromTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = CompleteProfileViewModel(repository: repository, session: session, now: { Sample.now }, sleep: { _ in })
        let checking = Task { await model.check() }
        await repository.meAnswers.requested()
        await repository.meAnswers.answer(.nameless)
        await checking.value
        #expect(model.isRequired)
        model.form.name = "Ana"

        let saving = Task { await model.save() }
        await repository.updateAnswers.requested()
        session.switchAccount()
        await repository.updateAnswers.answer(.sample)
        await saving.value

        #expect(model.email == nil)
        #expect(model.errorMessage == nil)
    }

    @Test func moreDiscardsTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = MoreViewModel(repository: repository, session: session, version: "1.2.3", legalTexts: { nil })

        let loading = Task { await model.load() }
        await repository.meAnswers.requested()
        session.switchAccount()
        await repository.meAnswers.answer(.sample)
        await loading.value

        #expect(model.me == nil)
        #expect(model.account == .placeholder)
    }

    @Test func moreForgetsTheAccountOfAnEndedSession() async {
        let repository = FakeAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = MoreViewModel(repository: repository, session: session, version: "1.2.3", legalTexts: { nil })
        await model.load()
        #expect(model.me == .sample)

        session.switchAccount()

        #expect(model.me == nil)
        #expect(model.account == .placeholder)
    }

    @Test func staffWelcomeDiscardsTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = StaffWelcomeViewModel(
            repository: repository,
            session: session,
            permissions: FixedNotificationPermissions(.authorized)
        )

        let loading = Task { await model.load() }
        await repository.meAnswers.requested()
        session.switchAccount()
        await repository.meAnswers.answer(.sample)
        await loading.value

        #expect(model.stage == .loading)
        #expect(model.greeting == "Hola")
    }

    @Test func staffWelcomeDiscardsAFailureFromTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = StaffWelcomeViewModel(
            repository: repository,
            session: session,
            permissions: FixedNotificationPermissions(.authorized)
        )

        let loading = Task { await model.load() }
        await repository.meAnswers.requested()
        session.switchAccount()
        await repository.meAnswers.fail(AppError(.offline))
        await loading.value

        #expect(model.stage == .loading)
    }

    @Test func myAccountDiscardsTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = AccountViewModel(repository: repository, session: session, now: { Sample.now })

        let loading = Task { await model.load() }
        await repository.meAnswers.requested()
        session.switchAccount()
        await repository.meAnswers.answer(.sample)
        await loading.value

        #expect(model.state == .loading)
        #expect(model.email == nil)
        #expect(model.form == ProfileForm())
    }

    @Test func myAccountDoesNotCarryTheFormToTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = AccountViewModel(repository: repository, session: session, now: { Sample.now })
        let loadingA = Task { await model.load() }
        await repository.meAnswers.requested()
        await repository.meAnswers.answer(.sample)
        await loadingA.value
        model.form.name = "Ana Editada"

        session.switchAccount()
        #expect(model.state == .loading)
        let loadingB = Task { await model.load() }
        await repository.meAnswers.requested()
        await repository.meAnswers.answer(.notStaff)
        await loadingB.value

        #expect(model.state == .loaded(.notStaff))
        #expect(model.form == ProfileForm(.notStaff))
    }

    @Test func myAccountDiscardsADeletionFromTheOtherAccount() async {
        let repository = GatedAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = AccountViewModel(repository: repository, session: session, now: { Sample.now })
        let loading = Task { await model.load() }
        await repository.meAnswers.requested()
        await repository.meAnswers.answer(.sample)
        await loading.value

        let deleting = Task { await model.deleteAccount() }
        await repository.deleteAnswers.requested()
        session.switchAccount()
        await repository.deleteAnswers.answer(.deleted)
        await deleting.value

        // La cuenta de B no se cierra por el borrado de A.
        #expect(!model.isDeleted)
        #expect(!session.calls.contains(.endAfterDeletion))
        #expect(session.isSignedIn)
    }

    @Test func deletingNeedsMyData() async {
        let repository = FakeAccountRepository()
        let model = AccountViewModel(repository: repository, session: FakeAccountSession(isSignedIn: true))

        await model.deleteAccount()

        #expect(await repository.deleteRequests == 0)
    }
}

/// E2, F1 y F4: cuándo se pide «Completar perfil».
@MainActor
@Suite("Cuenta: completar perfil, cuándo se pide")
struct CompleteProfileTimingTests {
    /// Los reintentos que se esperaron.
    private final class Waits: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [Duration] = []

        var delays: [Duration] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }

        func record(_ delay: Duration) {
            lock.lock()
            recorded.append(delay)
            lock.unlock()
        }
    }

    /// E2: con otra hoja abierta en la raíz, el perfil espera a que termine de cerrarse.
    @Test func neverOnTopOfAnotherSheet() async {
        let session = FakeAccountSession(isSignedIn: true)
        let model = CompleteProfileViewModel(repository: FakeAccountRepository(me: .nameless), session: session, sleep: { _ in })
        let signInSheet = UUID()
        #expect(!model.hasOpenSheet)
        model.holdPresentation(signInSheet)
        #expect(model.hasOpenSheet, "Lo que abre una notificación espera")

        await model.check()
        #expect(!model.isRequired)

        model.releasePresentation(signInSheet)
        #expect(model.isRequired)
        #expect(!model.hasOpenSheet)
    }

    @Test func waitsForEverySheet() async {
        let model = CompleteProfileViewModel(
            repository: FakeAccountRepository(me: .nameless),
            session: FakeAccountSession(isSignedIn: true),
            sleep: { _ in }
        )
        let first = UUID()
        let second = UUID()
        model.holdPresentation(first)
        model.holdPresentation(second)
        await model.check()

        model.releasePresentation(first)
        #expect(!model.isRequired)
        model.releasePresentation(second)
        #expect(model.isRequired)
    }

    /// El aviso de la sesión tampoco sale encima de una hoja ni de «Completar perfil».
    @Test func theNoticeWaitsToo() async {
        let session = FakeAccountSession(isSignedIn: true)
        let model = CompleteProfileViewModel(repository: FakeAccountRepository(), session: session, sleep: { _ in })
        await session.endAfterDeletion()
        #expect(model.showsNotice)

        let sheet = UUID()
        model.holdPresentation(sheet)
        #expect(!model.showsNotice)
        model.releasePresentation(sheet)
        #expect(model.showsNotice)
    }

    /// Mientras la pantalla tapa la app, y hasta que termina de cerrarse, la raíz no abre hojas
    /// (`isCovering`): lo que llega por una notificación espera.
    @Test func theRootWaitsUntilTheScreenFinishesClosing() async {
        let model = CompleteProfileViewModel(
            repository: FakeAccountRepository(me: .nameless),
            session: FakeAccountSession(isSignedIn: true),
            sleep: { _ in }
        )
        #expect(!model.isCovering)
        await model.check()
        #expect(model.isCovering)
        model.coverPresented()

        model.form.name = "Ana Torres"
        await model.save()
        #expect(!model.isRequired)
        // Ya no se pide, pero todavía se está cerrando.
        #expect(model.isCovering)

        model.coverDismissed()
        #expect(!model.isCovering)
    }

    /// El aviso de la sesión espera a que la pantalla termine de cerrarse.
    @Test func theNoticeWaitsForTheScreenToClose() async {
        let session = FakeAccountSession(isSignedIn: true)
        let model = CompleteProfileViewModel(repository: FakeAccountRepository(me: .nameless), session: session, sleep: { _ in })
        await model.check()
        model.coverPresented()

        await session.endAfterDeletion()
        #expect(!model.isRequired)
        #expect(!model.showsNotice)

        model.coverDismissed()
        #expect(model.showsNotice)
    }

    /// Mientras se sale desde la pantalla, «Cerrar sesión» se ve trabajando y no se guarda nada.
    @Test func whileSigningOutItShowsWorkAndSavesNothing() async {
        let unregistered = Gate<Void>()
        let fixture = SessionFixture(token: "vigente")
        fixture.device.unregisterWork = { try? await unregistered.wait() }
        let repository = FakeAccountRepository(me: .nameless)
        let model = CompleteProfileViewModel(repository: repository, session: fixture.session, sleep: { _ in })
        await model.check()
        #expect(model.isRequired)
        model.form.name = "Ana Torres"

        let signingOut = Task { await model.signOut() }
        await unregistered.requested()
        #expect(model.isSigningOut)
        await model.save()
        #expect(await repository.savedChanges.isEmpty)

        await unregistered.answer(())
        await signingOut.value
        #expect(!model.isSigningOut)
        #expect(!model.isRequired)
    }

    /// F1: si el primer `me` falla, reintenta con esperas cada vez más largas hasta que contesta.
    @Test func retriesTheFirstCheckWithGrowingWaits() async {
        let repository = FakeAccountRepository(me: .nameless, failing: true)
        let waits = Waits()
        let model = CompleteProfileViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: true),
            retryDelays: [.seconds(2), .seconds(5), .seconds(15)],
            sleep: { delay in
                waits.record(delay)
                if waits.delays.count == 2 {
                    await repository.setFailure(nil)
                }
            }
        )

        await model.check()

        #expect(waits.delays == [.seconds(2), .seconds(5)])
        #expect(await repository.requests == 3)
        #expect(model.isRequired)
    }

    @Test func givesUpAfterAFewTries() async {
        let repository = FakeAccountRepository(failing: true)
        let waits = Waits()
        let model = CompleteProfileViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: true),
            retryDelays: [.seconds(2), .seconds(5)],
            sleep: { waits.record($0) }
        )

        await model.check()

        #expect(waits.delays == [.seconds(2), .seconds(5)])
        #expect(await repository.requests == 3)
        #expect(!model.isRequired)
    }

    @Test func stopsRetryingWhenTheSessionChanges() async {
        let repository = FakeAccountRepository(failing: true)
        let session = FakeAccountSession(isSignedIn: true)
        let model = CompleteProfileViewModel(
            repository: repository,
            session: session,
            retryDelays: [.seconds(2), .seconds(5)],
            sleep: { _ in await session.signOut() }
        )

        await model.check()

        #expect(await repository.requests == 1)
    }

    /// F1 y F4: al volver al frente se vuelve a revisar, y abre una sesión guardada que no se había leído.
    @Test func returningToTheForegroundRestoresAndChecks() async {
        let session = FakeAccountSession(isSignedIn: false)
        session.savedSession = true
        let repository = FakeAccountRepository(me: .nameless)
        let model = CompleteProfileViewModel(repository: repository, session: session, sleep: { _ in })

        await model.becameActive()

        #expect(session.isSignedIn)
        #expect(model.isRequired)
        #expect(await repository.requests == 1)
    }

    @Test func returningToTheForegroundChecksAgain() async {
        let repository = FakeAccountRepository(me: .nameless, failing: true)
        let model = CompleteProfileViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: true),
            retryDelays: [],
            sleep: { _ in }
        )
        await model.check()
        #expect(!model.isRequired)

        await repository.setFailure(nil)
        await model.becameActive()

        #expect(model.isRequired)
    }
}

/// Lo que esperaba a entrar (registrarse a un evento) sigue cuando la cuenta ya está lista.
@MainActor
@Suite("Cuenta: seguir después de entrar")
struct AccountReadyTests {
    @Test func waitsForTheCheckTheProfileAndTheSheets() async {
        let session = FakeAccountSession(isSignedIn: true)
        let repository = FakeAccountRepository(me: .nameless)
        let model = CompleteProfileViewModel(repository: repository, session: session, sleep: { _ in })
        // «Entrar» todavía se está cerrando y la revisión no ha contestado.
        let signInSheet = UUID()
        model.holdPresentation(signInSheet)
        #expect(!model.isAccountReady)

        await model.check()
        model.releasePresentation(signInSheet)
        // Le falta el nombre: primero «Completar perfil».
        #expect(model.isRequired)
        #expect(!model.isAccountReady)
        model.coverPresented()

        model.form.name = "Ana Torres"
        await model.save()
        #expect(!model.isAccountReady, "La pantalla todavía se está cerrando")
        model.coverDismissed()
        #expect(model.isAccountReady)

        let otherSheet = UUID()
        model.holdPresentation(otherSheet)
        #expect(!model.isAccountReady)
    }

    @Test func notWithoutAnAnswerOrForAnotherSession() async {
        let failing = CompleteProfileViewModel(
            repository: FakeAccountRepository(failing: true),
            session: FakeAccountSession(isSignedIn: true),
            retryDelays: [],
            sleep: { _ in }
        )
        await failing.check()
        #expect(!failing.isAccountReady, "Sin saber si falta el perfil, no se sigue")

        let session = FakeAccountSession(isSignedIn: true)
        let model = CompleteProfileViewModel(repository: FakeAccountRepository(), session: session, sleep: { _ in })
        await model.check()
        #expect(model.isAccountReady)
        session.switchAccount()
        #expect(!model.isAccountReady, "Lo revisado era de otra sesión")
    }
}
