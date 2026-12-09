import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import FamilyFeature

@MainActor
@Suite("Familia: «¿Eres tú?»")
struct InvitationTests {
    private let session = FixedSession(isSignedIn: false)
    private let changes = FamilyChangeCounter()
    private let registrations = RegistrationChangeCounter()

    private func open(_ repository: any FamilyRepository = FakeFamilyRepository()) -> InvitationViewModel {
        InvitationViewModel(
            token: "tok_1",
            repository: repository,
            session: session,
            changes: changes,
            registrationChanges: registrations
        )
    }

    /// Abre la invitación ya cargada, con un repositorio que contesta cuando la prueba quiere.
    private func loaded() async -> (InvitationViewModel, GatedFamily) {
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.preview.requested()
        await gated.preview.answer(.sample)
        await load.value
        return (model, gated)
    }

    // MARK: - La vista previa

    @Test func whoInvitesAndWithWhatName() async {
        let model = open()
        #expect(model.title == "Invitación a una familia")
        await model.load()
        #expect(model.title == "Daniel te agregó a su familia")
        #expect(model.question == "¿Eres Ana Torres?")
        #expect(model.nameNote == "Tu cuenta toma el lugar de «Ana Torres» en la familia de Daniel Ramírez. El nombre de tu perfil se "
            + "queda como está; si todavía no tienes uno, «Ana Torres» pasa a ser tu nombre en «Mi cuenta», tus registros y tus solicitudes.")
        #expect(model.expiry?.hasPrefix("La invitación vence el ") == true)
        #expect(model.canAccept, "Se ve sin sesión: aceptar pide entrar después")
    }

    @Test func anInvitationThatNoLongerWorks() async {
        let model = open(FakeFamilyRepository(invitation: nil))
        await model.load()
        #expect(model.state == .empty)
        #expect(!model.canAccept)
        model.requestAccept()
        #expect(model.sheet == nil)
        #expect(!model.isConfirming)
    }

    @Test func withSharingOffItSaysItIsNotAvailable() async {
        let repository = FakeFamilyRepository()
        await repository.setFailure(AppError(.failed, code: "feature_disabled"))
        let model = open(repository)
        await model.load()
        #expect(model.isUnavailable)
        #expect(!model.canAccept)
        model.requestAccept()
        #expect(model.sheet == nil)
    }

    @Test func aFailedLoadCanBeRetriedAndACancelledOneIsNotAnError() async {
        let repository = FakeFamilyRepository(failing: true)
        let model = open(repository)
        await model.load()
        #expect(model.state.error?.reason == .offline)
        await repository.setFailure(nil)
        await model.load()
        #expect(model.state.value == .sample)

        let gated = GatedFamily()
        let cancelled = open(gated)
        let task = Task { await cancelled.load() }
        await gated.preview.requested()
        task.cancel()
        await gated.preview.fail(CancellationError())
        await task.value
        #expect(cancelled.state == .loading)
    }

    // MARK: - Aceptar con sesión

    @Test func signedInItConfirmsThenJoins() async {
        session.isSignedIn = true
        let (model, gated) = await loaded()
        model.requestAccept()
        #expect(model.sheet == nil)
        #expect(model.isConfirming)

        let accept = Task { await model.accept() }
        await gated.accept.requested()
        #expect(model.isAccepting)
        #expect(!model.isConfirming)
        #expect(!model.canAccept)
        // Un segundo toque no manda otra.
        _ = Task { await model.accept() }
        await settle()
        #expect(await gated.calls.count("accept") == 1)
        await gated.accept.answer(.joined(.sample))
        await accept.value
        #expect(model.outcome == .joined(members: "Daniel Ramírez, Ana Torres, Mateo y Emma"))
        #expect(changes.version == 1)
        #expect(registrations.version == 1, "Mis registros, mis boletos y lo guardado sin señal se vuelven a pedir")
        #expect(!model.canAccept)
    }

    @Test func everyRefusalHasItsText() async {
        session.isSignedIn = true
        let cases: [(AcceptOutcome, InvitationViewModel.Outcome)] = [
            (.alreadyInFamily("Ya eres parte de esta familia."),
             .refused(title: "Ya estás en una familia", message: "Ya eres parte de esta familia.", action: .openFamily)),
            (.alreadyInFamily("Tu cuenta ya pertenece a una familia con más miembros. Sal de ella (o quita a sus miembros) para aceptar."),
             .refused(title: "Ya estás en una familia",
                      message: "Tu cuenta ya pertenece a una familia con más miembros. Sal de ella (o quita a sus miembros) para aceptar.",
                      action: .openFamily)),
            (.alreadyRegistered("Tú y la persona invitada tienen lugar (o esperan lugar) en el mismo evento. Cancela uno de los dos antes de aceptar."),
             .refused(title: "Tienen lugar en el mismo evento",
                      message: "Tú y la persona invitada tienen lugar (o esperan lugar) en el mismo evento. Cancela uno de los dos antes de aceptar.",
                      action: .openMyEvents)),
            (.expired("La invitación venció, se canceló o ya se usó. Pide una nueva."),
             .refused(title: "Esta invitación ya no sirve", message: "La invitación venció, se canceló o ya se usó. Pide una nueva.", action: nil)),
            // Sin texto de la API, el de siempre.
            (.expired(""), .refused(title: "Esta invitación ya no sirve", message: "La invitación venció, se canceló o ya se usó. Pide una nueva.", action: nil)),
            (.alreadyInFamily(""), .refused(title: "Ya estás en una familia", message: "Tu cuenta ya pertenece a una familia.", action: .openFamily)),
        ]
        for (result, expected) in cases {
            let repository = FakeFamilyRepository()
            await repository.setAcceptOutcome(result)
            let model = open(repository)
            await model.load()
            await model.accept()
            #expect(model.outcome == expected)
        }
        #expect(changes.version == 0, "Si no se unió, nada cambió")
        #expect(registrations.version == 0)
    }

    @Test func aFailureCanBeRetried() async {
        session.isSignedIn = true
        let (model, gated) = await loaded()
        let first = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.fail(AppError(.offline))
        await first.value
        #expect(model.problem == AppError(.offline).message)
        #expect(model.outcome == nil)
        #expect(model.canAccept)

        let second = Task { await model.accept() }
        await gated.accept.requested()
        #expect(model.problem == nil)
        await gated.accept.answer(.joined(.sample))
        await second.value
        #expect(model.outcome != nil)
    }

    // MARK: - La respuesta que se pierde

    @Test func ifTheAnswerWasLostAndTheRetrySaysUsedTheAccountIsAlreadyIn() async {
        session.isSignedIn = true
        let (model, gated) = await loaded()
        // La API unió la cuenta, pero la respuesta no llegó.
        let first = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.fail(AppError(.offline))
        await first.value
        #expect(model.problem == AppError(.offline).message)
        #expect(changes.version == 0)

        // El reintento dice que la invitación ya se usó: se pregunta por mi familia, que ya tiene a los demás.
        let retry = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.answer(.expired("La invitación venció, se canceló o ya se usó. Pide una nueva."))
        await gated.family.requested()
        #expect(model.isAccepting, "Mientras pregunta, no se acepta otra vez")
        await gated.family.answer(.sample)
        await retry.value
        #expect(model.outcome == .joinedBefore(members: "Daniel Ramírez, Ana Torres, Mateo y Emma"))
        #expect(changes.version == 1, "La familia cambió")
        #expect(registrations.version == 1, "Y de quién son mis registros y boletos")
    }

    @Test func ifTheAnswerWasLostButIAmStillAloneItSaysItNoLongerWorks() async {
        session.isSignedIn = true
        let (model, gated) = await loaded()
        let first = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.fail(AppError(.failed))
        await first.value

        let retry = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.answer(.expired("La invitación venció, se canceló o ya se usó. Pide una nueva."))
        await gated.family.requested()
        await gated.family.answer(Family(id: "f_solo", members: [member("p_9", "Ana", isMe: true, hasAccount: true)]))
        await retry.value
        #expect(model.outcome == .refused(
            title: "Esta invitación ya no sirve", message: "La invitación venció, se canceló o ya se usó. Pide una nueva.", action: nil
        ))
        // No se sabe si el primer intento cambió algo: se vuelve a pedir lo mío.
        #expect(changes.version == 1)
        #expect(registrations.version == 1)
    }

    @Test func anAnswerTheAPIGaveIsNotALostOne() async {
        session.isSignedIn = true
        let repository = FakeFamilyRepository()
        let model = open(repository)
        await model.load()
        // La API contestó con un código: no unió la cuenta.
        await repository.setFailure(AppError(.failed, code: "internal_error"))
        await model.accept()
        #expect(model.problem != nil)
        await repository.setFailure(nil)
        await repository.setAcceptOutcome(.expired("x"))
        let requests = await repository.familyRequests
        await model.accept()
        #expect(model.outcome == .refused(title: "Esta invitación ya no sirve", message: "x", action: nil))
        #expect(await repository.familyRequests == requests, "No hay nada que volver a preguntar")
        #expect(changes.version == 0)
        #expect(registrations.version == 0)
    }

    @Test func aFamilyThatArrivesWithAnotherSessionIsNotShown() async {
        session.isSignedIn = true
        let (model, gated) = await loaded()
        let first = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.fail(AppError(.offline))
        await first.value

        let retry = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.answer(.expired("x"))
        await gated.family.requested()
        session.switchAccount()
        await gated.family.answer(.sample)
        await retry.value
        #expect(model.outcome == nil)
    }

    @Test func sharingTurnedOffWhenAccepting() async {
        session.isSignedIn = true
        let (model, gated) = await loaded()
        let accept = Task { await model.accept() }
        await gated.accept.requested()
        await gated.accept.fail(AppError(.failed, code: "feature_disabled"))
        await accept.value
        #expect(model.isUnavailable)
        #expect(model.problem == nil)
        #expect(!model.canAccept)
    }

    @Test func anAnswerForAnotherSessionIsNotShown() async {
        session.isSignedIn = true
        let (model, gated) = await loaded()
        let accept = Task { await model.accept() }
        await gated.accept.requested()
        session.switchAccount()
        await gated.accept.answer(.joined(.sample))
        await accept.value
        #expect(model.outcome == nil)
        #expect(changes.version == 0)

        let failing = Task { await model.accept() }
        await gated.accept.requested()
        session.isSignedIn = false
        await gated.accept.fail(AppError(.offline))
        await failing.value
        #expect(model.problem == nil)
    }

    @Test func withoutSessionAcceptingSendsNothing() async {
        let repository = FakeFamilyRepository()
        let model = open(repository)
        await model.load()
        await model.accept()
        #expect(await repository.accepted.isEmpty)
    }

    // MARK: - Aceptar sin sesión: «Entrar» y la marca de «seguir»

    /// La vista previa otra vez, ya con sesión (la pantalla la pide al entrar).
    private func reload(_ model: InvitationViewModel, _ gated: GatedFamily) async {
        let reload = Task { await model.load() }
        await gated.preview.requested()
        await gated.preview.answer(.sample)
        await reload.value
    }

    @Test func withoutSessionItSignsInAndContinuesWhenTheAccountIsReady() async {
        let (model, gated) = await loaded()
        model.requestAccept()
        #expect(model.sheet == .signIn)
        #expect(!model.isConfirming)

        session.isSignedIn = true
        model.sheet = nil
        #expect(!model.isConfirming, "Falta que la cuenta quede lista (perfil completo, sin hojas encima)")
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming, "Falta la vista previa con la sesión nueva")
        await reload(model, gated)
        #expect(model.isConfirming)

        // La marca ya se usó: otro aviso no vuelve a abrir.
        model.isConfirming = false
        model.accountReadinessChanged(false)
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming)
    }

    @Test func theAccountCanBeReadyBeforeTheSheetCloses() async {
        let (model, gated) = await loaded()
        model.requestAccept()
        session.isSignedIn = true
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming, "Con «Entrar» abierta no se abre otra cosa encima")
        await reload(model, gated)
        #expect(!model.isConfirming)
        model.sheet = nil
        #expect(model.isConfirming)
    }

    @Test func afterSigningInTheConfirmationWaitsForThePreviewThatSaysWhatIsShared() async {
        // Sin sesión la API no dice cuántos registros se comparten; con ella, sí.
        let gated = GatedFamily()
        let model = open(gated)
        let first = Task { await model.load() }
        await gated.preview.requested()
        await gated.preview.answer(.sample)
        await first.value
        model.requestAccept()
        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming, "La vista previa de antes de entrar no dice cuántos registros")

        let again = Task { await model.load() }
        await gated.preview.requested()
        #expect(!model.isConfirming)
        await gated.preview.answer(InvitationPreview(
            inviterName: "Daniel Ramírez", invitedName: "Ana Torres", expiresAt: InvitationPreview.sample.expiresAt, registrationsToShare: 2
        ))
        await again.value
        #expect(model.isConfirming)
        #expect(model.registrationsNote == "2 registros vigentes tuyos pasan a verse en la familia de Daniel Ramírez.")
    }

    @Test func closingSignInWithoutEnteringDropsTheMark() async {
        let (model, _) = await loaded()
        model.requestAccept()
        model.sheet = nil
        // Entra después por otro lado: es otra sesión, ya no se sigue.
        session.isSignedIn = true
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming)
    }

    @Test func aSessionThatChangesBeforeBeingReadyDropsTheMark() async {
        let (model, _) = await loaded()
        model.requestAccept()
        session.isSignedIn = true
        model.sheet = nil
        // Antes de completar el perfil, sale o entra con otra cuenta.
        session.switchAccount()
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming)
    }

    @Test func whenItCanNoLongerBeAcceptedTheMarkIsDropped() async {
        // Se apagó la función mientras entraba (lo dijo la API al cargar de nuevo).
        let gated = GatedFamily()
        let model = open(gated)
        let load = Task { await model.load() }
        await gated.preview.requested()
        await gated.preview.answer(.sample)
        await load.value
        model.requestAccept()
        session.isSignedIn = true
        model.sheet = nil

        let reload = Task { await model.load() }
        await gated.preview.requested()
        await gated.preview.fail(AppError(.failed, code: "feature_disabled"))
        await reload.value
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming)

        // Y si la invitación ya no sirve, tampoco.
        session.isSignedIn = false
        let other = open(gated)
        let first = Task { await other.load() }
        await gated.preview.requested()
        await gated.preview.answer(.sample)
        await first.value
        other.requestAccept()
        #expect(other.sheet == .signIn)
        session.isSignedIn = true
        other.sheet = nil
        let gone = Task { await other.load() }
        await gated.preview.requested()
        await gated.preview.answer(nil)
        await gone.value
        other.accountReadinessChanged(true)
        #expect(!other.isConfirming)
    }

    /// La vista previa con sesión, que dice cuántos registros se comparten.
    private let withCount = InvitationPreview(
        inviterName: "Daniel Ramírez", invitedName: "Ana Torres", expiresAt: InvitationPreview.sample.expiresAt, registrationsToShare: 2
    )

    @Test func ifThePreviewOfThisSessionFailedTappingAgainDoesNotConfirmWithoutIt() async {
        // Entró; la vista previa con su sesión no llegó. Tocar otra vez «Sí, soy yo» no abre la confirmación sin el conteo:
        // dice por qué, la vuelve a pedir (cargando) y sigue cuando llega.
        let (model, gated) = await loaded()
        model.requestAccept()
        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(true)
        let reload = Task { await model.load() }
        await gated.preview.requested()
        await gated.preview.fail(AppError(.offline))
        await reload.value
        #expect(!model.isConfirming)
        #expect(model.previewProblem == "No pudimos revisar la invitación con tu cuenta. No hay conexión. Revisa tu internet e inténtalo de nuevo.")

        model.requestAccept()
        #expect(!model.isConfirming, "Sin la vista previa de esta sesión no se confirma")
        await gated.preview.requested()
        #expect(model.isWaitingForPreview, "Se ve cargando")
        #expect(model.previewProblem == nil)
        await gated.preview.answer(withCount)
        await eventually("se abre la confirmación al llegar") { model.isConfirming }
        #expect(model.registrationsNote == "2 registros vigentes tuyos pasan a verse en la familia de Daniel Ramírez.")
        #expect(!model.isWaitingForPreview)
    }

    @Test func ifThePreviewOfThisSessionIsOnItsWayTappingWaitsForIt() async {
        let (model, gated) = await loaded()
        // Entró por otro lado: la pantalla la vuelve a pedir con la sesión.
        session.isSignedIn = true
        let reload = Task { await model.load() }
        await gated.preview.requested()
        model.requestAccept()
        #expect(!model.isConfirming, "La de antes de entrar no dice cuántos registros")
        #expect(model.isWaitingForPreview)
        await gated.preview.answer(withCount)
        await reload.value
        #expect(model.isConfirming)
        #expect(model.registrationsNote == "2 registros vigentes tuyos pasan a verse en la familia de Daniel Ramírez.")
    }

    @Test func thePreviewOfAnotherSessionIsNotShownNorCounts() async {
        // La pedida sin sesión llega después de entrar: no se muestra ni sirve para confirmar.
        let gated = GatedFamily()
        let model = open(gated)
        let old = Task { await model.load() }
        await gated.preview.requested()
        session.isSignedIn = true
        let fresh = Task { await model.load() }
        await gated.preview.requested(2)
        await gated.preview.answerNewest(withCount)
        await fresh.value
        await gated.preview.answer(.sample)
        await old.value
        #expect(model.registrationsNote == "2 registros vigentes tuyos pasan a verse en la familia de Daniel Ramírez.")
        model.requestAccept()
        #expect(model.isConfirming)
    }

    @Test func signedInTheMarkIsNotNeeded() async {
        session.isSignedIn = true
        let (model, _) = await loaded()
        model.requestAccept()
        #expect(model.isConfirming)
        model.isConfirming = false
        // Avisos de la app sin haber pasado por «Entrar» no abren nada.
        model.accountReadinessChanged(true)
        #expect(!model.isConfirming)
    }
}
