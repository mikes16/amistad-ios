import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import GroupsFeature

/// Pedir unirse y mi perfil, contestados cuando la prueba los suelta.
private actor HeldJoin: GroupsRepository, JoinProfileRepository {
    let answers = Gate<String>()
    let profile = Gate<Me>()
    private(set) var joinRequests = 0

    func requestToJoin(groupId: GroupSummary.ID, name: String?, phone: String?) async throws -> String {
        joinRequests += 1
        return try await answers.wait()
    }

    func me() async throws -> Me { try await profile.wait() }

    func groups(after cursor: String?, filter: GroupFilter) async throws -> Page<GroupSummary> { throw AppError(.failed) }
    func group(id: GroupSummary.ID) async throws -> GroupDetail { throw AppError(.failed) }
}

/// Mi perfil, que tarda y, si cancelan la tarea, falla como el real.
private actor SlowProfile: JoinProfileRepository {
    private(set) var requests = 0

    func me() async throws -> Me {
        requests += 1
        do {
            try await Task.sleep(for: .seconds(30))
        } catch {
            throw APIError.transport(URLError(.cancelled))
        }
        return Me.sample
    }
}

private func me(phone: String?) -> Me {
    Me(personId: "p_1", name: "Ana Lucía Torres", email: nil, phone: phone, birthDate: nil)
}

@MainActor
@Suite("Grupos: «Quiero unirme»")
struct GroupJoinTests {
    private let session = FixedSession(isSignedIn: true)

    private func open(
        repository: any GroupsRepository = FakeGroupsRepository(),
        profiles: any JoinProfileRepository = FixedJoinProfile(),
        group: GroupSummary = GroupSummary.samples[0],
        sent: @escaping @MainActor () -> Void = {}
    ) -> GroupJoinViewModel {
        GroupJoinViewModel(group: group, repository: repository, profiles: profiles, session: session, sent: sent)
    }

    @Test func itShowsWhatIsSharedAndSendsIt() async {
        let repository = FakeGroupsRepository()
        var sent = 0
        let model = open(repository: repository, profiles: FixedJoinProfile(me(phone: "844 123 4567")), sent: { sent += 1 })
        #expect(!model.canSend, "Sin el perfil todavía no")
        #expect(!model.needsPhone, "Ni se pide el celular")
        await model.load()
        #expect(model.name == "Ana Lucía Torres")
        #expect(model.profilePhone == "844 123 4567")
        #expect(!model.needsPhone)

        await model.send()
        #expect(model.sentMessage == "Recibimos tu solicitud. Quien dirige el grupo se pondrá en contacto contigo.")
        #expect(sent == 1)
        let requests = await repository.joinRequests
        #expect(requests.count == 1)
        #expect(requests.first?.groupId == "g_1")
        #expect(requests.first?.name == "Ana Lucía Torres", "Por si al perfil le faltara: la API usa el del perfil")
        #expect(requests.first?.phone == nil, "El celular del perfil lo toma la API")
        #expect(!model.canSend, "Ya se mandó")
    }

    @Test func withoutAPhoneInTheProfileItIsAskedHere() async {
        let repository = FakeGroupsRepository()
        let model = open(repository: repository, profiles: FixedJoinProfile(me(phone: "  ")))
        await model.load()
        #expect(model.needsPhone)

        await model.send()
        #expect(model.phoneProblem != nil, "Sin celular no se manda")
        model.phone = "844-12"
        #expect(model.phoneProblem == nil, "Escribir quita el aviso")
        await model.send()
        #expect(model.phoneProblem != nil)
        #expect(await repository.joinRequests.isEmpty)

        model.phone = " 844 123 4567 "
        await model.send()
        #expect(await repository.joinRequests.first?.phone == "844 123 4567")
        #expect(model.sentMessage != nil)
    }

    @Test func aTypedPhoneIsCheckedLikeTheAPI() async {
        let repository = FakeGroupsRepository()
        let model = open(repository: repository, profiles: FixedJoinProfile(me(phone: nil)))
        await model.load()
        // La regla única (`PhoneNumber`): un espacio raro o un `+` en medio tampoco.
        for phone in ["844 123 4567 ext 12", "٨٤٤١٢٣٤٥٦٧", "844123456", "844\t123\t4567", "52+8441234567"] {
            model.phone = phone
            await model.send()
            #expect(model.phoneProblem == "Escribe un celular válido (de 10 a 15 dígitos).", "\(phone)")
        }
        #expect(await repository.joinRequests.isEmpty)
        model.phone = "844.123.4567"
        await model.send()
        #expect(await repository.joinRequests.first?.phone == "844.123.4567")
    }

    @Test func aProfilePhoneThatBreaksTheRuleIsAskedHere() async {
        // Los dos los guardó el perfil antes de la regla única; la API ya no los usa y toma el que se escriba aquí.
        for saved in ["8441234", "844 123 4567 cel"] {
            let repository = FakeGroupsRepository()
            let model = open(repository: repository, profiles: FixedJoinProfile(me(phone: saved)))
            await model.load()
            #expect(model.profilePhoneIsIncomplete, "\(saved)")
            #expect(model.profilePhone == nil, "\(saved): no se muestra como el que se comparte")
            #expect(model.needsPhone, "\(saved): se escribe aquí, sin ir a «Mi cuenta»")
            #expect(model.phoneHelp == "El celular de tu perfil no está completo. Se manda solo con esta solicitud; no se guarda en tu perfil.")
            #expect(model.canSend)

            model.phone = " 844 123 4567 "
            await model.send()
            #expect(await repository.joinRequests.first?.phone == "844 123 4567", "\(saved)")
            #expect(model.sentMessage != nil)
        }
    }

    @Test func whenTheAPIAsksForThePhoneItIsAskedRightThere() async {
        // El perfil tenía uno que sirve, pero ya no (lo borró en otro teléfono): la API contesta `validation_failed` en
        // `input.phone`.
        let repository = FakeGroupsRepository()
        let model = open(repository: repository, profiles: FixedJoinProfile(me(phone: "8441234567")))
        await model.load()
        #expect(!model.needsPhone)
        await repository.setFailure(JoinPhoneRejected(message: "Escribe tu celular."))

        await model.send()

        #expect(model.needsPhone, "Se pide aquí mismo")
        #expect(model.phoneProblem == "Escribe tu celular.", "Con el texto de la API, junto al campo")
        #expect(model.problem == nil, "No es un error general")
        #expect(model.phoneHelp == "Escribe tu celular. Se manda solo con esta solicitud; no se guarda en tu perfil.")
        #expect(model.canSend)

        await repository.setFailure(nil)
        model.phone = "844 765 4321"
        await model.send()
        #expect(await repository.joinRequests.map(\.phone) == [nil, "844 765 4321"])
        #expect(model.sentMessage != nil)
    }

    @Test func whenAnotherAccountSignedInItDoesNotOfferToSignIn() async {
        // Lo que pasó es que entró otra cuenta: no hay que entrar, sino cerrar (lo de esta hoja era de la otra).
        var signIns = 0
        let model = GroupJoinViewModel(
            group: GroupSummary.samples[0], repository: FakeGroupsRepository(), profiles: FixedJoinProfile(me(phone: "8441234567")),
            session: session, sent: {}, signIn: { signIns += 1 }
        )
        await model.load()
        session.switchAccount()

        #expect(model.sessionChanged)
        #expect(!model.needsSignIn)
        model.signIn()
        #expect(signIns == 0)
    }

    @Test func aLongProfileNameIsSentAsLongAsTheAPIAccepts() async {
        // El perfil acepta hasta 200 caracteres; aquí la API, hasta 120 (si no, `validation_failed` en `input.name`).
        let long = String(repeating: "Ana Lucía ", count: 20).trimmingCharacters(in: .whitespaces)
        let repository = FakeGroupsRepository()
        let model = open(repository: repository, profiles: FixedJoinProfile(Me(personId: "p", name: long, email: nil, phone: "8441234567", birthDate: nil)))
        await model.load()
        await model.send()
        let sent = await repository.joinRequests.first?.name
        #expect(sent == String(long.prefix(120)))
        #expect(sent.map { $0.utf16.count } == 120)
        // Contado como la API (JavaScript): una letra de dos unidades no se parte.
        let emoji = String(repeating: "a", count: 119) + "👋🏽" + "b"
        #expect(GroupJoinViewModel.nameToSend(emoji) == String(repeating: "a", count: 119))
        #expect(GroupJoinViewModel.nameToSend("") == nil)
    }

    @Test func whenTheSessionEndedItLeadsToSignIn() async {
        let held = HeldJoin()
        var signIns = 0
        let model = GroupJoinViewModel(
            group: GroupSummary.samples[0], repository: held, profiles: FixedJoinProfile(me(phone: "8441234567")),
            session: session, sent: {}, signIn: { signIns += 1 }
        )
        await model.load()
        #expect(!model.needsSignIn)
        model.signIn()
        #expect(signIns == 0, "Con sesión no se ofrece")

        let sending = Task { await model.send() }
        await held.answers.requested()
        // La API contestó `unauthenticated` y la sesión se cerró (lo hace la sesión de la app, no la hoja).
        session.isSignedIn = false
        await held.answers.fail(AppError(.unauthenticated, code: "unauthenticated"))
        await sending.value

        #expect(model.needsSignIn, "Lleva a entrar")
        #expect(model.problem == nil, "No es un error genérico")
        #expect(!model.canSend)
        model.signIn()
        #expect(signIns == 1)
    }

    @Test func aDoubleTapSendsOnce() async {
        let held = HeldJoin()
        let model = open(repository: held, profiles: FixedJoinProfile(me(phone: "8441234567")))
        await model.load()
        let first = Task { await model.send() }
        await held.answers.requested()
        #expect(model.isSending)
        #expect(!model.canSend, "El botón se apaga mientras se manda")
        await model.send()
        #expect(await held.joinRequests == 1)
        await held.answers.answer("Recibimos tu solicitud.")
        await first.value
        #expect(model.sentMessage == "Recibimos tu solicitud.")
    }

    @Test func aNetworkFailureLetsRetry() async {
        let repository = FakeGroupsRepository(failing: false)
        let model = open(repository: repository, profiles: FixedJoinProfile(me(phone: "8441234567")))
        await model.load()
        await repository.setFailure(AppError(.offline))
        await model.send()
        #expect(model.problem == "No pudimos mandar tu solicitud. \(AppError(.offline).message)")
        #expect(model.canSend, "Se puede reintentar")

        await repository.setFailure(nil)
        await model.send()
        #expect(model.problem == nil)
        #expect(model.sentMessage != nil)
        #expect(await repository.joinRequests.count == 2)
    }

    @Test func whatTheAPIRejectsHasItsText() async {
        let gone = open(profiles: FixedJoinProfile(me(phone: "8441234567")), group: group("g_gone"))
        await gone.load()
        await gone.send()
        #expect(gone.isBlocked)
        #expect(gone.problem == "Este grupo ya no está en el directorio.")
        #expect(!gone.canSend)

        #expect(GroupJoinViewModel.text(for: AppError(.failed, code: "rate_limited")) == "Demasiados intentos. Espera un momento.")
        #expect(GroupJoinViewModel.text(for: AppError(.failed, code: "rate_limited", retryAfter: 120)) == "Demasiados intentos. Espera 2 minutos e inténtalo de nuevo.")
        // La sesión sigue, pero la API no pudo comprobarla: se dice, y se puede reintentar (no lleva a entrar).
        #expect(GroupJoinViewModel.text(for: AppError(.sessionUnverified, code: "unauthenticated")) == "No pudimos verificar tu sesión. Inténtalo de nuevo en un momento.")
    }

    @Test func withoutAMessageFromTheAPIThereIsOneOfItsOwn() async {
        let held = HeldJoin()
        let model = open(repository: held, profiles: FixedJoinProfile(me(phone: "8441234567")))
        await model.load()
        let sending = Task { await model.send() }
        await held.answers.requested()
        await held.answers.answer("")
        await sending.value
        #expect(model.sentMessage == "Recibimos tu solicitud.")
    }

    @Test func aFailureFromAnotherSessionIsNotShown() async {
        let held = HeldJoin()
        let model = open(repository: held, profiles: FixedJoinProfile(me(phone: "8441234567")))
        await model.load()
        let sending = Task { await model.send() }
        await held.answers.requested()
        session.switchAccount()
        await held.answers.fail(AppError(.offline))
        await sending.value
        #expect(model.problem == nil)
        #expect(model.sessionChanged)
    }

    @Test func anAnswerFromAnotherSessionIsNotShown() async {
        let held = HeldJoin()
        var sent = 0
        let model = open(repository: held, profiles: FixedJoinProfile(me(phone: "8441234567")), sent: { sent += 1 })
        await model.load()
        let sending = Task { await model.send() }
        await held.answers.requested()
        session.isSignedIn = false
        await held.answers.answer("Recibimos tu solicitud.")
        await sending.value
        #expect(model.sentMessage == nil)
        #expect(sent == 0)
        #expect(model.sessionChanged)
        #expect(!model.canSend)
    }

    @Test func aProfileFromAnotherSessionIsNotShown() async {
        let held = HeldJoin()
        let model = open(profiles: held)
        let loading = Task { await model.load() }
        await held.profile.requested()
        session.switchAccount()
        await held.profile.answer(me(phone: "8441234567"))
        await loading.value
        #expect(model.name == nil)
        #expect(!model.canSend)
    }

    @Test func aProfileShownIsHiddenIfTheSessionChanges() async {
        let model = open(profiles: FixedJoinProfile(me(phone: "8441234567")))
        await model.load()
        #expect(model.name == "Ana Lucía Torres")
        session.switchAccount()
        #expect(model.name == nil)
        #expect(model.profilePhone == nil)
        #expect(!model.canSend)
    }

    @Test func aCancelledProfileIsNotAnError() async {
        let profiles = SlowProfile()
        let model = open(profiles: profiles)
        let loading = Task { await model.load() }
        for _ in 0 ..< 10_000 where await profiles.requests < 1 { await Task.yield() }
        loading.cancel()
        await loading.value
        #expect(model.state == .loading, "Cerrar la hoja no es «Sin conexión»")
    }

    @Test func aFailedProfileSaysSoAndRetries() async {
        let profiles = FixedJoinProfile(me(phone: "8441234567"))
        await profiles.setFailure(AppError(.offline))
        let model = open(profiles: profiles)
        await model.load()
        #expect(model.state.error?.reason == .offline)
        #expect(!model.canSend)
        await profiles.setFailure(nil)
        await model.load()
        #expect(model.name == "Ana Lucía Torres")
    }
}
