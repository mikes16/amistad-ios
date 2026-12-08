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
        for phone in ["844 123 4567 ext 12", "٨٤٤١٢٣٤٥٦٧", "844123456"] {
            model.phone = phone
            await model.send()
            #expect(model.phoneProblem == "Escribe un celular válido: 10 dígitos, o con la lada del país.", "\(phone)")
        }
        #expect(await repository.joinRequests.isEmpty)
        model.phone = "844.123.4567"
        await model.send()
        #expect(await repository.joinRequests.first?.phone == "844.123.4567")
    }

    @Test func aShortPhoneInTheProfileLeadsToMyAccount() async {
        let repository = FakeGroupsRepository()
        let profiles = FixedJoinProfile(me(phone: "8441234"))
        let model = open(repository: repository, profiles: profiles)
        await model.load()
        #expect(model.profilePhoneIsIncomplete, "Mi cuenta lo guardó, pero la API de grupos no lo acepta")
        #expect(!model.needsPhone, "No se puede escribir otro: con sesión manda el del perfil")
        #expect(!model.canSend)
        await model.send()
        #expect(await repository.joinRequests.isEmpty)

        // Lo corrige en «Mi cuenta» y vuelve: se pide el perfil de nuevo.
        await profiles.set(me(phone: "844 123 4567"))
        await model.load()
        #expect(!model.profilePhoneIsIncomplete)
        #expect(model.canSend)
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
        #expect(GroupJoinViewModel.text(for: AppError(.failed, code: "validation_failed")) == "No pudimos verificar tu sesión. Inténtalo de nuevo en un momento.")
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
