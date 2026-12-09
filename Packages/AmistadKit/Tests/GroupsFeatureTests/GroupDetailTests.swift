import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import GroupsFeature

/// Un grupo que tarda y, si cancelan la tarea, falla como el real.
private actor SlowGroup: GroupsRepository {
    private(set) var requests = 0
    private var slow = true

    func setSlow(_ value: Bool) { slow = value }

    func group(id: GroupSummary.ID) async throws -> GroupDetail {
        requests += 1
        if slow {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                throw APIError.transport(URLError(.cancelled))
            }
        }
        return GroupDetail(group: GroupSummary.samples[0], description: LocalizedText(es: "En casa."))
    }

    func groups(after cursor: String?, filter: GroupFilter) async throws -> Page<GroupSummary> { throw AppError(.failed) }
    func requestToJoin(groupId: GroupSummary.ID, name: String?, phone: String?) async throws -> String { throw AppError(.failed) }
}

@MainActor
@Suite("Grupos: el detalle")
struct GroupDetailTests {
    private let session = FixedSession(isSignedIn: false)

    private func open(
        _ summary: GroupSummary = GroupSummary.samples[0],
        repository: any GroupsRepository = FakeGroupsRepository(),
        isEnabled: @escaping @MainActor () -> Bool = { true }
    ) -> GroupDetailViewModel {
        GroupDetailViewModel(group: summary, repository: repository, profiles: FixedJoinProfile(), session: session, isEnabled: isEnabled)
    }

    @Test func startsWithWhatTheDirectoryBroughtAndAddsTheDescription() async {
        let repository = FakeGroupsRepository()
        let model = open(repository: repository)
        #expect(model.title == "Matrimonios Norte")
        #expect(model.overline == "Grupos pequeños · Norte")
        #expect(model.schedule == "Miércoles · 8:00 p.m.")
        #expect(model.leader == "Familia Garza")
        #expect(model.zone == "Zona Norte")
        #expect(model.place == nil, "Sin lugar: no se inventa")
        #expect(model.description == nil)

        await model.loadIfNeeded()
        #expect(model.description == "Matrimonios que se reúnen en casa a platicar y orar.")

        // Ya llegó: al volver no se pide de nuevo.
        await model.loadIfNeeded()
        #expect(await repository.groupRequests == ["g_1"])
    }

    @Test func withoutZoneOrLeaderThereIsNothingToSay() {
        let model = open(group("g_9", "Clase", type: .class, weekday: nil, time: nil))
        #expect(model.overline == "Clases")
        #expect(model.schedule == nil)
        #expect(model.leader == nil)
        #expect(model.zone == nil)
    }

    @Test func aCancelledLoadIsNotAnErrorAndIsAskedAgain() async {
        let repository = SlowGroup()
        let model = open(repository: repository)
        let first = Task { await model.loadIfNeeded() }
        for _ in 0 ..< 10_000 where await repository.requests < 1 { await Task.yield() }

        // Mientras va en camino, aparecer otra vez no pide otra.
        let again = Task { await model.loadIfNeeded() }
        for _ in 0 ..< 200 { await Task.yield() }
        #expect(await repository.requests == 1)
        again.cancel()
        await again.value

        first.cancel()
        await first.value
        #expect(model.detailError == nil, "Cambiar de pestaña no es «Sin conexión»")

        await repository.setSlow(false)
        await model.loadIfNeeded()
        #expect(model.description == "En casa.")
    }

    @Test func aFailedLoadKeepsTheGroupWithANoticeAndRetries() async {
        let repository = FakeGroupsRepository(failing: true)
        let model = open(repository: repository)
        await model.loadIfNeeded()
        #expect(model.detailError?.reason == .offline)
        #expect(model.title == "Matrimonios Norte", "Se queda lo del directorio")
        #expect(model.canJoin, "Para unirse basta con lo del directorio")

        await repository.setFailure(nil)
        await model.loadIfNeeded()
        #expect(model.detailError == nil)
        #expect(model.description != nil)
    }

    @Test func aGroupThatIsGoneIsNotOfferedToJoin() async {
        let model = open(group("g_gone"))
        await model.loadIfNeeded()
        #expect(model.isGone)
        #expect(!model.canJoin)
        model.join()
        #expect(model.sheet == nil)
    }

    @Test func withGroupsTurnedOffJoiningIsNotOffered() {
        let model = open(isEnabled: { false })
        #expect(!model.canJoin)
        model.join()
        #expect(model.sheet == nil)
    }

    @Test func signedInJoiningOpensTheConfirmation() {
        session.isSignedIn = true
        let model = open()
        model.join()
        #expect(model.sheet == .join)
        #expect(model.joinModel != nil)

        model.sheet = nil
        #expect(model.joinModel == nil, "Al cerrarse la hoja se suelta")
    }

    @Test func withoutSessionItSignsInAndContinuesWhenTheAccountIsReady() {
        let model = open()
        model.join()
        #expect(model.sheet == .signIn)

        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(false)
        #expect(model.sheet == nil, "Espera a que la cuenta quede lista")
        model.accountReadinessChanged(true)
        #expect(model.sheet == .join)
        #expect(model.joinModel != nil)

        // Ya siguió: otra vez lista no vuelve a abrir.
        model.sheet = nil
        model.accountReadinessChanged(false)
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil)
    }

    @Test func itContinuesWhicheverComesFirstClosingOrReady() {
        let model = open()
        model.join()
        session.isSignedIn = true
        // La app avisa que la cuenta quedó lista antes de que termine de cerrarse «Entrar».
        model.accountReadinessChanged(true)
        #expect(model.sheet == .signIn)
        model.sheet = nil
        #expect(model.sheet == .join, "Sigue al cerrarse la hoja, sin esperar otro aviso")
    }

    @Test func whenTheAPISaysTheGroupIsGoneTheDetailKnows() async throws {
        session.isSignedIn = true
        let model = open(group("g_gone"))
        model.join()
        let join = try #require(model.joinModel)
        await join.load()
        join.phone = "8441234567"
        await join.send()
        #expect(join.isBlocked)
        #expect(model.isGone)
        #expect(!model.canJoin, "Ya no se ofrece «Quiero unirme»")
    }

    @Test func tappingAgainHerselfReleasesTheMark() {
        let model = open()
        model.join()
        session.isSignedIn = true
        model.sheet = nil
        // Antes de que la cuenta quede lista, toca «Quiero unirme» ella misma y cierra la confirmación.
        model.join()
        #expect(model.sheet == .join)
        model.sheet = nil
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil, "Ya lo pidió ella: no se vuelve a abrir solo")
    }

    @Test func theMarkIsReleasedIfSignInIsClosedWithoutSigningIn() {
        let model = open()
        model.join()
        model.sheet = nil
        session.isSignedIn = true
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil, "Entró por otro lado: no se sigue")
    }

    @Test func theMarkIsReleasedIfTheSessionEndsOrChangesBeforeTheAccountIsReady() {
        let model = open()
        model.join()
        session.isSignedIn = true
        model.sheet = nil
        // Sale (o cambia de cuenta) antes de quedar lista, y vuelve a entrar.
        session.isSignedIn = false
        session.isSignedIn = true
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil)
    }

    @Test func theMarkIsReleasedIfSomethingFails() async {
        let model = open(group("g_gone"))
        model.join()
        session.isSignedIn = true
        model.sheet = nil
        await model.loadIfNeeded()
        #expect(model.isGone)
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil, "El grupo ya no está")

        var enabled = true
        let off = open(isEnabled: { enabled })
        session.isSignedIn = false
        off.join()
        session.isSignedIn = true
        off.sheet = nil
        enabled = false
        off.accountReadinessChanged(true)
        #expect(off.sheet == nil, "Se apagaron los grupos")
    }

    @Test func whenTheSessionEndsWhileJoiningItSignsInAndComesBack() async throws {
        session.isSignedIn = true
        let repository = FakeGroupsRepository()
        let model = open(repository: repository)
        model.join()
        let join = try #require(model.joinModel)
        await join.load()
        // La sesión se cerró con la hoja abierta (la API contestó `unauthenticated` al mandar: ver `GroupJoinTests`).
        session.isSignedIn = false
        #expect(join.needsSignIn)

        join.signIn()
        #expect(model.sheet == .signIn, "«Entrar», no un error")

        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(true)
        #expect(model.sheet == .join, "Con la cuenta lista vuelve a la confirmación")
        let again = try #require(model.joinModel)
        #expect(again !== join, "Una hoja nueva, con la sesión de ahora")
        await again.load()
        again.phone = "8441234567"
        await again.send()
        #expect(again.sentMessage != nil)
        #expect(model.isRequested)
    }

    @Test func sentMarksTheGroupWhileTheSessionLasts() async throws {
        session.isSignedIn = true
        let model = open()
        model.join()
        let join = try #require(model.joinModel)
        await join.load()
        join.phone = "8441234567"
        await join.send()
        #expect(model.isRequested)
        #expect(!model.canJoin, "«Solicitud enviada» en lugar de «Quiero unirme»")

        session.switchAccount()
        #expect(!model.isRequested, "Con otra cuenta no se ve como enviada")
        #expect(model.canJoin)
    }
}
