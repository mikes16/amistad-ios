@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

@MainActor
@Suite("Servidores: las solicitudes de acceso desde el equipo")
struct TeamAccessRequestsTests {
    let session = FakeStaffSession()
    let me: ProfileBox
    let fake: FakeStaffRepository
    /// El equipo y las solicitudes los contesta la prueba: así se ve que se vuelven a leer.
    let repository: GatedTeam
    let online = Online()

    static let ernesto = TeamAccessRequest.samples[0]
    static let fernanda = TeamAccessRequest.samples[1]

    init() {
        me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.coordination, id: "g_me", expiresAt: TeamTests.myExpiry)], endsOn: CalendarDay(year: 2026, month: 12, day: 13))]))
        fake = FakeStaffRepository(assignments: [
            CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(.perSession, day: 12)],
            CalendarDay(year: 2026, month: 12, day: 13): [scannerAssignment(.perSession, day: 13)],
        ])
        repository = GatedTeam(fake, gatesTeam: true, gatesRequests: true)
    }

    /// Abierta: el equipo de siempre y las dos solicitudes de ejemplo.
    func opened() async -> TeamViewModel {
        let me = me
        let online = online
        let model = TeamViewModel(
            eventId: "ev_1", repository: repository, session: session, profile: { me.value }, isOnline: { online.value }, now: { doorNow }
        )
        let opening = Task { await model.open() }
        await readAgain(team: TeamTests.team, requests: [Self.ernesto, Self.fernanda])
        await opening.value
        return model
    }

    /// Contesta la siguiente lectura del equipo y luego la de las solicitudes.
    func readAgain(team: [TeamMember], requests: [TeamAccessRequest]) async {
        await repository.teams.requested()
        await repository.teams.answer(team)
        await repository.requests.requested()
        await repository.requests.answer(requests)
    }

    static let ernestoMember = TeamMember(personId: "p_ernesto", name: "Ernesto Gil", isMe: false, grants: [
        TeamGrant(id: "g_e1", permission: .checkin, dayId: nil, sessionId: nil, expiresAt: TeamTests.myExpiry, expired: false, editable: true, grantedBy: "Daniel"),
    ])

    @Test func theyAreShownAsTheyArriveAndWithoutAnAccountOnlyRejected() async throws {
        let model = await opened()
        #expect(model.requestRows.map(\.id) == ["rq_ernesto", "rq_fernanda"], "La más vieja primero, como llegan")
        let ernesto = try #require(model.requestRows.first)
        #expect(ernesto.name == "Ernesto Gil")
        #expect(ernesto.detail.hasPrefix("Pide Entrada · "))
        #expect(ernesto.canApprove)
        #expect(ernesto.note == nil)
        let fernanda = model.requestRows[1]
        #expect(fernanda.detail.hasPrefix("No dijo qué permiso · "))
        #expect(!fernanda.canApprove)
        #expect(fernanda.note == "Ya no tiene cuenta: solo se puede rechazar.")
        model.approve("rq_fernanda")
        #expect(model.editing == nil, "Sin cuenta no se le puede dar permiso")
    }

    @Test func approvingStartsWithWhatWasAskedWithinMyCoordinationAndReadsEverythingAgain() async throws {
        let model = await opened()
        model.approve("rq_ernesto")
        let editor = try #require(model.editing)
        #expect(editor.saveTitle == "Aprobar")
        #expect(editor.title == "Ernesto Gil")
        #expect(editor.drafts.map(\.permission) == [.checkin], "Lo que pidió")
        #expect(editor.drafts[0].scope == editor.scopeOptions[0].scope)
        #expect(editor.drafts[0].expires, "Mi Coordinación vence: lo que doy también")
        #expect(editor.drafts[0].expiresAt == TeamTests.myExpiry)

        let saving = Task { await editor.save() }
        await repository.decisions.requested()
        let decided = await repository.log.decided
        #expect(decided.count == 1)
        #expect(decided.first?.requestId == "rq_ernesto")
        #expect(decided.first?.approved == true)
        #expect(decided.first?.permissions == [PermissionInput(permission: .checkin, dayId: nil, sessionId: nil, expiresAt: TeamTests.myExpiry)])
        #expect(await repository.log.sets.isEmpty, "Se aprueba, no se fijan permisos aparte")
        await repository.decisions.answer(.approved(Self.ernesto.deciding(.approved, at: doorNow), member: Self.ernestoMember))
        await saving.value
        #expect(model.editing == nil)
        // Aprobar puede cerrar otras de la misma persona: se leen otra vez el equipo y las solicitudes.
        await readAgain(team: TeamTests.team + [Self.ernestoMember], requests: [Self.fernanda])
        await waitUntil { model.requestRows.map(\.id) == ["rq_fernanda"] }
        #expect(model.rows.map(\.name).contains("Ernesto Gil"))
        #expect(model.requestsNotice == nil)
    }

    @Test func withoutPermissionsOrWithMoreThanTwentyItIsNotSent() async throws {
        let model = await opened()
        model.approve("rq_ernesto")
        let editor = try #require(model.editing)
        editor.remove(editor.drafts[0].id)
        await editor.save()
        #expect(editor.problem == "Dale al menos un permiso para aprobarla.")
        for _ in 0..<21 {
            editor.add()
        }
        for index in editor.drafts.indices {
            editor.drafts[index].scope = .session("se_\(index)")
        }
        await editor.save()
        #expect(editor.problem == "Se pueden dar hasta 20 permisos a la vez.")
        #expect(await repository.log.decided.isEmpty)
    }

    @Test(arguments: [StaffAccessRequest.Status.approved, .rejected, .cancelled])
    func aRequestNoLongerPendingIsSaidAndEverythingIsReadAgain(status: StaffAccessRequest.Status) async throws {
        let model = await opened()
        model.approve("rq_ernesto")
        let editor = try #require(model.editing)
        let saving = Task { await editor.save() }
        await repository.decisions.requested()
        await repository.decisions.answer(.notPending(status, message: "Esa solicitud ya se decidió o se canceló. Recarga la lista."))
        await saving.value
        #expect(model.editing == nil)
        let what = switch status {
        case .approved: "ya se aprobó"
        case .rejected: "ya se rechazó"
        default: "se canceló"
        }
        #expect(model.requestsNotice == "Esa solicitud \(what) (pudo decidirla otra persona). Ya se ve cómo quedó.")
        await readAgain(team: TeamTests.team, requests: [Self.fernanda])
        await waitUntil { model.requestRows.map(\.id) == ["rq_fernanda"] }
    }

    @Test func rejectingTakesItOutAndIfItWasDecidedEverythingIsReadAgain() async throws {
        let model = await opened()
        let rejecting = Task { await model.reject("rq_fernanda") }
        await repository.decisions.requested()
        #expect(model.rejecting == "rq_fernanda")
        await repository.decisions.answer(.rejected(Self.fernanda.deciding(.rejected, at: doorNow)))
        await rejecting.value
        #expect(model.requestRows.map(\.id) == ["rq_ernesto"])
        #expect(model.rejecting == nil)
        #expect(await repository.log.decided.map(\.approved) == [false])

        // La respuesta se perdió y alguien más la aprobó: se dice y se lee otra vez.
        let again = Task { await model.reject("rq_ernesto") }
        await repository.decisions.requested()
        await repository.decisions.answer(.notPending(.approved, message: "Esa solicitud ya se decidió o se canceló. Recarga la lista."))
        await readAgain(team: TeamTests.team + [Self.ernestoMember], requests: [])
        await again.value
        #expect(model.requestsNotice == "Esa solicitud ya se aprobó (pudo decidirla otra persona). Ya se ve cómo quedó.")
        #expect(model.requestRows.isEmpty)
        #expect(model.rows.map(\.name).contains("Ernesto Gil"))
    }

    @Test(arguments: [
        ("not_found", "Esa solicitud ya no es de un evento que coordinas (o tu Coordinación terminó)."),
        ("permission_denied", "Esa solicitud es tuya: tus permisos los decide otra persona."),
    ])
    func whatSaysItCanNoLongerBeDecidedClosesItAndReadsAgain(code: String, text: String) async throws {
        let model = await opened()
        model.approve("rq_ernesto")
        let editor = try #require(model.editing)
        let saving = Task { await editor.save() }
        await repository.decisions.requested()
        await repository.decisions.fail(AppError(.failed, code: code))
        await saving.value
        #expect(model.editing == nil)
        #expect(model.requestsNotice == text)
        await readAgain(team: TeamTests.team, requests: [])
        await waitUntil { model.requestRows.isEmpty }

        // Al rechazar, lo mismo.
        let rejecting = Task { await model.reject("rq_ernesto") }
        #expect(model.requestRows.isEmpty, "Ya no está")
        await rejecting.value
        #expect(await repository.log.decided.count == 1, "No se manda: ya no está en la lista")
    }

    @Test func anotherErrorKeepsTheEditorOpenWithItsText() async throws {
        let model = await opened()
        model.approve("rq_ernesto")
        let editor = try #require(model.editing)
        let saving = Task { await editor.save() }
        await repository.decisions.requested()
        await repository.decisions.fail(AppError(.offline))
        await saving.value
        #expect(model.editing === editor, "Sigue abierto para intentarlo otra vez")
        #expect(editor.problem?.isEmpty == false)
        #expect(model.requestsNotice == nil)
    }

    @Test func whatTheAPIMarksGoesOnItsRowAndAnAccountThatIsGoneClosesIt() async throws {
        let model = await opened()
        model.approve("rq_ernesto")
        let editor = try #require(model.editing)
        let saving = Task { await editor.save() }
        await repository.decisions.requested()
        await repository.decisions.fail(StaffRejected(
            message: "No puede vencer después que tu permiso de Coordinación.",
            fields: ["input.permissions.0.expiresAt": "No puede vencer después que tu permiso de Coordinación."]
        ))
        await saving.value
        #expect(editor.drafts[0].error == "No puede vencer después que tu permiso de Coordinación.")
        #expect(model.editing === editor)

        // Quien pidió ya no tiene cuenta: se dice y se lee otra vez (solo se puede rechazar).
        editor.drafts[0].error = nil
        let again = Task { await editor.save() }
        await repository.decisions.requested()
        await repository.decisions.fail(StaffRejected(message: "Esa persona ya no tiene cuenta.", fields: ["input.requestId": "Esa persona ya no tiene cuenta."]))
        await again.value
        #expect(model.editing == nil)
        #expect(model.requestsNotice == "Esa persona ya no tiene cuenta.")
        await readAgain(team: TeamTests.team, requests: [Self.fernanda])
        await waitUntil { model.requestRows.map(\.id) == ["rq_fernanda"] }
    }

    @Test func withoutSignalNothingIsDecided() async {
        let model = await opened()
        online.value = false
        await model.reject("rq_fernanda")
        #expect(model.requestsNotice == "Sin conexión. Las solicitudes se deciden con red.")
        #expect(await repository.log.decided.isEmpty)
    }

    // MARK: - Lo que contesta la API

    @Test func theRealAnswers() async throws {
        let requests = try await RealBoxOfficeTests.repository("StaffAccessRequests.real").accessRequests(eventId: "ev_1")
        #expect(requests.map(\.name) == ["Rita Pide", "Saúl Pide"])
        #expect(requests.map(\.permission) == [.checkin, nil])
        #expect(requests.allSatisfy { $0.hasAccount && $0.status == .pending && $0.decidedAt == nil })

        let permissions = [PermissionInput(permission: .checkin, dayId: nil, sessionId: "se_1", expiresAt: nil)]
        let approve = { (name: String) in try await RealBoxOfficeTests.repository("StaffApproveAccessRequest.\(name)").approve(requestId: "rq", permissions: permissions) }
        guard case .approved(let request, let member) = try await approve("aprobada") else {
            Issue.record("Aprobada")
            return
        }
        #expect(request.status == .approved)
        #expect(member.name == "Rita Pide")
        #expect(member.grants.map(\.permission) == [.checkin])
        guard case .approved(_, let capped) = try await approve("aprobada-con-vencimiento") else {
            Issue.record("Aprobada con vencimiento")
            return
        }
        #expect(capped.grants.first?.expiresAt != nil)
        #expect(try await approve("ya-no-pendiente") == .notPending(.approved, message: "Esa solicitud ya se decidió o se canceló. Recarga la lista."))
        // Borrar la cuenta cancela lo que pidió.
        #expect(try await approve("sin-cuenta") == .notPending(.cancelled, message: "Esa solicitud ya se decidió o se canceló. Recarga la lista."))
        await #expect(throws: StaffRejected(
            message: "No puede vencer después que tu permiso de Coordinación.",
            fields: ["input.permissions.0.expiresAt": "No puede vencer después que tu permiso de Coordinación."]
        )) { try await approve("vence-despues") }
        await #expect(throws: StaffRejected(message: "Elige al menos un permiso.", fields: ["input.permissions": "Elige al menos un permiso."])) {
            try await approve("sin-permisos")
        }

        let reject = { (name: String) in try await RealBoxOfficeTests.repository("StaffRejectAccessRequest.\(name)").reject(requestId: "rq") }
        guard case .rejected(let rejected) = try await reject("rechazada") else {
            Issue.record("Rechazada")
            return
        }
        #expect(rejected.status == .rejected)
        #expect(rejected.decidedAt != nil)
        #expect(try await reject("ya-no-pendiente") == .notPending(.rejected, message: "Esa solicitud ya se decidió o se canceló. Recarga la lista."))
        #expect(try await reject("sin-cuenta") == .notPending(.cancelled, message: "Esa solicitud ya se decidió o se canceló. Recarga la lista."))
        do {
            _ = try await reject("no-encontrada")
            Issue.record("not_found")
        } catch {
            #expect(TeamText.decisionFailure(AppError(error)) == "Esa solicitud ya no es de un evento que coordinas (o tu Coordinación terminó).")
        }
    }
}

/// Espera, con tope, a que se cumpla lo que deja una tarea suelta del view model (como volver a leer).
@MainActor
func waitUntil(_ condition: () -> Bool, within limit: Duration = .seconds(30), file: StaticString = #fileID, line: UInt = #line) async {
    let start = ContinuousClock.now
    while !condition() {
        guard ContinuousClock.now - start < limit else {
            Issue.record("No se cumplió en \(limit) (\(file):\(line))")
            return
        }
        await Task.yield()
    }
}
