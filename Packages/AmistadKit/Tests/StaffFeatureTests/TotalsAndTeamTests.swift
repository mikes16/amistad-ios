import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Los totales que contesta la prueba.
final class GatedTotals: TotalsRepository, Sendable {
    let answers = Gate<StaffTotals>()

    func totals(eventId: String) async throws -> StaffTotals {
        try await answers.wait()
    }
}

/// Una fila de totales.
func totalsRow(session: String? = nil, day: String? = nil, label: String, registered: Int = 10, arrived: Int = 4) -> TotalsRow {
    TotalsRow(
        sessionId: session, dayId: day, label: label, registered: registered, arrived: arrived, pendingPayment: 2,
        amountDueCents: 50000,
        payments: [TotalsRow.Payments(method: .cash, count: 3, amountCents: 105_000), TotalsRow.Payments(method: .card, count: 1, amountCents: 35000)],
        credentials: [TotalsRow.Credentials(kind: .badge, count: 4)]
    )
}

@MainActor
@Suite("Servidores: totales")
struct TotalsTests {
    let session = FakeStaffSession()
    let me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.totals)])]))
    let repository = GatedTotals()
    let clock = Clock(doorNow)

    func model(sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in throw CancellationError() }) -> TotalsViewModel {
        let me = me
        let clock = clock
        return TotalsViewModel(eventId: "ev_1", repository: repository, session: session, profile: { me.value }, now: { clock.now }, sleep: sleep)
    }

    func load(_ model: TotalsViewModel, _ totals: StaffTotals) async {
        let loading = Task { await model.load() }
        await repository.answers.requested()
        await repository.answers.answer(totals)
        await loading.value
    }

    @Test func rowsBySessionWithTheTotalLast() async throws {
        let model = model()
        let totals = StaffTotals(
            eventId: "ev_1", checkinMode: .perSession, generatedAt: doorNow.addingTimeInterval(-60),
            total: totalsRow(label: "Total", registered: 20, arrived: 9),
            rows: [totalsRow(session: "se_6", label: "2026-12-12 18:00"), totalsRow(session: "se_8", label: "2026-12-12 20:00", arrived: 5)]
        )
        await load(model, totals)
        #expect(model.rows.map(\.title) == ["Función del sábado 12 de diciembre, 6:00 p.m.", "Función del sábado 12 de diciembre, 8:00 p.m.", "Total"])
        #expect(model.rows.map(\.short) == ["Sáb 6:00 p.m.", "Sáb 8:00 p.m.", "Total"])
        let first = try #require(model.current)
        #expect(first.registered == 10)
        #expect(first.arrived == 4)
        #expect(first.missing == 6)
        #expect(first.arrivedShare == 0.4)
        #expect(first.arrivedTitle == "Llegaron")
        #expect(first.credentials == ["Gafetes entregados: 4"])
        #expect(first.payments.map(\.title) == ["Efectivo en taquilla", "En línea con tarjeta"])
        #expect(first.payments[0].detail == "3 pagos")
        #expect(first.payments[0].amount == "$1,050")
        #expect(first.pending == "2 personas con pago pendiente · faltan $500")
        model.selected = "total"
        #expect(model.current?.registered == 20)
        #expect(model.updated(at: doorNow) == "Actualizado a las 6:59 p.m. · hace 1 min")
    }

    @Test func rowsByDayWithAnEntryPerDay() async {
        let model = model()
        await load(model, StaffTotals(
            eventId: "ev_1", checkinMode: .perDay, generatedAt: doorNow,
            total: totalsRow(label: "Total"),
            rows: [totalsRow(day: "d_12", label: "2026-12-12"), totalsRow(day: "d_13", label: "2026-12-13")]
        ))
        #expect(model.rows.map(\.title) == ["Sábado 12 de diciembre", "Domingo 13 de diciembre", "Total"])
        #expect(model.rows.map(\.short) == ["Sáb 12", "Dom 13", "Total"])
        #expect(model.current?.arrivedTitle == "Llegaron ese día")
        // Una etiqueta que no se entiende se dice tal cual.
        #expect(TotalsViewModel.names(totalsRow(day: "d_x", label: "otro día")) == ("otro día", "otro día"))
    }

    @Test func theyAreAskedAgainEveryMinuteWithTheScreenInSight() async {
        let sleeps = Gate<Void>()
        let model = model(sleep: { _ in try await sleeps.wait() })
        await load(model, StaffTotals.sample(eventId: "ev_1", at: doorNow))
        let refreshing = Task { await model.keepFresh() }
        await sleeps.requested()
        await sleeps.answer(())
        await repository.answers.requested()
        await repository.answers.answer(StaffTotals.sample(eventId: "ev_1", at: doorNow.addingTimeInterval(60)))
        await sleeps.requested()
        #expect(model.visible?.generatedAt == doorNow.addingTimeInterval(60))
        refreshing.cancel()
        await sleeps.fail(CancellationError())
        await refreshing.value
    }

    @Test func withoutSignalTheLastOnesStayWithTheirTime() async {
        let model = model()
        await load(model, StaffTotals.sample(eventId: "ev_1", at: doorNow))
        let failing = Task { await model.load() }
        await repository.answers.requested()
        await repository.answers.fail(AppError(.offline))
        await failing.value
        #expect(model.visible?.generatedAt == doorNow, "Se queda lo último")
        #expect(model.problem == "Sin conexión: son los de la última vez.")
        #expect(model.updated(at: doorNow.addingTimeInterval(600)) == "Actualizado a las 7:00 p.m. · hace 10 min")

        let fresh = self.model()
        let first = Task { await fresh.load() }
        await repository.answers.requested()
        await repository.answers.fail(AppError(.offline))
        await first.value
        #expect(fresh.visible == nil)
        #expect(fresh.problem == "Sin conexión. Los totales necesitan red.")
    }

    @Test func losingThePermissionClosesThemAndAnotherSessionDoesNotSeeThem() async {
        let model = model()
        await load(model, StaffTotals.sample(eventId: "ev_1", at: doorNow))
        me.value = profile([staffEvent("ev_1", grants: [grant(.checkin)])])
        #expect(model.visible == nil)
        #expect(model.closedNotice == "Ya no tienes el permiso de Totales en este evento.")
        me.value = profile([staffEvent("ev_1", grants: [grant(.totals)])])
        session.switchAccount()
        #expect(model.visible == nil, "Lo de la otra sesión no se muestra")

        // Una respuesta que llega con otra sesión no se muestra.
        let late = self.model()
        let loading = Task { await late.load() }
        await repository.answers.requested()
        session.switchAccount()
        await repository.answers.answer(StaffTotals.sample(eventId: "ev_1", at: doorNow))
        await loading.value
        #expect(late.visible == nil)
    }

    @Test func withoutThePermissionTheyAreNotAsked() async {
        me.value = profile([staffEvent("ev_1", grants: [grant(.checkin)])])
        let fake = FakeStaffRepository()
        let me = me
        let model = TotalsViewModel(eventId: "ev_1", repository: fake, session: session, profile: { me.value }, now: { doorNow })
        await model.load()
        #expect(await fake.totalsRequests == 0)
        #expect(model.closedNotice != nil)
    }
}

/// El equipo que contesta la prueba; guarda lo que se mandó.
final class GatedTeam: StaffRepository, TeamRepository, Sendable {
    let fake: FakeStaffRepository
    let sets = Gate<TeamMember>()
    /// Con `gatesTeam`, la lista del equipo también la contesta la prueba.
    let teams = Gate<[TeamMember]>()
    let gatesTeam: Bool
    /// Con `gatesRequests`, las solicitudes pendientes también las contesta la prueba.
    let requests = Gate<[TeamAccessRequest]>()
    let gatesRequests: Bool
    /// Lo que contesta aprobar o rechazar.
    let decisions = Gate<AccessDecision>()
    let log = SetLog()

    init(_ fake: FakeStaffRepository, gatesTeam: Bool = false, gatesRequests: Bool = false) {
        self.fake = fake
        self.gatesTeam = gatesTeam
        self.gatesRequests = gatesRequests
    }

    func me() async throws -> StaffProfile { try await fake.me() }
    func assignments(on date: CalendarDay) async throws -> [StaffAssignment] { try await fake.assignments(on: date) }
    func event(id: String) async throws -> StaffAssignment { try await fake.event(id: id) }
    func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest {
        try await fake.requestAccess(eventId: eventId, permission: permission)
    }
    func search(eventId: String, query: String) async throws -> [RosterRegistration] { [] }
    func accessRequests(eventId: String) async throws -> [TeamAccessRequest] {
        gatesRequests ? try await requests.wait() : try await fake.accessRequests(eventId: eventId)
    }
    func approve(requestId: String, permissions: [PermissionInput]) async throws -> AccessDecision {
        await log.decide(requestId: requestId, approved: true, permissions: permissions)
        return try await decisions.wait()
    }
    func reject(requestId: String) async throws -> AccessDecision {
        await log.decide(requestId: requestId, approved: false, permissions: [])
        return try await decisions.wait()
    }
    func team(eventId: String) async throws -> [TeamMember] {
        gatesTeam ? try await teams.wait() : try await fake.team(eventId: eventId)
    }
    func setPermissions(eventId: String, personId: String, permissions: [PermissionInput]) async throws -> TeamMember {
        await log.add(personId: personId, permissions: permissions)
        return try await sets.wait()
    }
}

actor SetLog {
    private(set) var sets: [(personId: String, permissions: [PermissionInput])] = []
    private(set) var decided: [(requestId: String, approved: Bool, permissions: [PermissionInput])] = []

    func add(personId: String, permissions: [PermissionInput]) { sets.append((personId, permissions)) }
    func decide(requestId: String, approved: Bool, permissions: [PermissionInput]) { decided.append((requestId, approved, permissions)) }
}

@MainActor
@Suite("Servidores: el equipo")
struct TeamTests {
    let session = FakeStaffSession()
    let me: ProfileBox
    let fake: FakeStaffRepository
    let repository: GatedTeam
    let online = Online()
    /// Mi Coordinación vence el 13 a las 11 p.m.
    static let myExpiry = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 23)) ?? Date()

    init() {
        me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.coordination, id: "g_me", expiresAt: Self.myExpiry)], endsOn: CalendarDay(year: 2026, month: 12, day: 13))]))
        fake = FakeStaffRepository(assignments: [
            CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(.perSession, day: 12)],
            CalendarDay(year: 2026, month: 12, day: 13): [scannerAssignment(.perSession, day: 13)],
        ])
        repository = GatedTeam(fake)
    }

    static let ana = TeamMember(personId: "p_ana", name: "Ana Torres", isMe: false, grants: [
        TeamGrant(id: "g_a1", permission: .checkin, dayId: nil, sessionId: "se_6", expiresAt: myExpiry, expired: false, editable: true, grantedBy: "Daniel"),
        TeamGrant(id: "g_a2", permission: .totals, dayId: nil, sessionId: nil, expiresAt: nil, expired: false, editable: false, grantedBy: "Pastor"),
        TeamGrant(id: "g_a3", permission: .coordination, dayId: "d_12", sessionId: nil, expiresAt: nil, expired: false, editable: false, grantedBy: "Pastor"),
    ])

    static let team = [
        TeamMember(personId: "p_1", name: "Daniel Ramírez", isMe: true, grants: [
            TeamGrant(id: "g_me", permission: .coordination, dayId: nil, sessionId: nil, expiresAt: myExpiry, expired: false, editable: false, grantedBy: "Pastor"),
        ]),
        ana,
        TeamMember(personId: "p_luis", name: "Luis Treviño", isMe: false, grants: [
            TeamGrant(id: "g_l1", permission: .boxOffice, dayId: nil, sessionId: nil, expiresAt: doorNow.addingTimeInterval(-60), expired: true, editable: true, grantedBy: "Daniel"),
        ]),
    ]

    func model(repository: GatedTeam? = nil, opening: Bool = true) async -> TeamViewModel {
        await fake.setTeam(Self.team)
        let me = me
        let online = online
        let model = TeamViewModel(
            eventId: "ev_1", repository: repository ?? self.repository, session: session, profile: { me.value }, isOnline: { online.value },
            now: { doorNow }
        )
        if opening { await model.open() }
        return model
    }

    /// Un editor de una persona, sin la pantalla del equipo.
    func editor(_ member: TeamMember, coordination: [StaffGrant], repository: any TeamRepository) -> TeamMemberEditor {
        TeamMemberEditor(
            eventId: "ev_1", member: member, coordination: coordination, calendar: TeamCalendar(), repository: repository,
            session: session, isOnline: { true }, now: { doorNow }, onSaved: { _ in }
        )
    }

    @Test func iComeFirstWithoutEditingMyselfAndWhatICannotChangeSaysWhy() async throws {
        let model = await model()
        #expect(model.rows.map(\.name) == ["Daniel Ramírez", "Ana Torres", "Luis Treviño"])
        let mine = try #require(model.rows.first)
        #expect(mine.isMe)
        #expect(!mine.canEdit)
        model.edit("p_1")
        #expect(model.editing == nil, "No puedo cambiar mis permisos")
        let ana = model.rows[1]
        #expect(ana.grants.map(\.title) == ["Entrada", "Totales", "Coordinación"])
        #expect(ana.grants[0].scope == "Función del sábado 12 de diciembre, 6:00 p.m.")
        #expect(ana.grants[0].expiry == "Vence el domingo 13 de diciembre, 11:00 p.m.")
        #expect(ana.grants[1].note == "Fuera de tu alcance.")
        #expect(ana.grants[2].note == "La da la iglesia desde el panel.")
        #expect(ana.grants[2].scope == "El sábado 12 de diciembre")
        #expect(model.rows[2].grants[0].expired)
        #expect(model.rows[2].grants[0].expiry?.hasPrefix("Venció el") == true)
        #expect(model.scope == "Coordinas todo el evento.")
    }

    @Test func theSetOfAPersonIsEditedWithinMyScopeAndSentWhole() async throws {
        let model = await model()
        model.edit("p_ana")
        let editor = try #require(model.editing)
        #expect(editor.drafts.map(\.permission) == [.checkin], "Solo lo que puedo cambiar")
        #expect(editor.readOnly.map(\.id) == ["g_a2", "g_a3"])
        #expect(!editor.permissionOptions.contains(.coordination))
        #expect(editor.scopeOptions.map(\.title).first == "Todo el evento")
        #expect(editor.scopeOptions.contains { $0.scope == .session("se_8") })
        #expect(!editor.scopeOptions.contains { $0.scope == .session("se_x") }, "Una función cancelada no")

        editor.add()
        editor.drafts[1].permission = .boxOffice
        editor.drafts[1].scope = .session("se_8")
        #expect(editor.drafts[1].expires, "Mi Coordinación vence: el permiso nuevo también")
        #expect(editor.drafts[1].expiresAt == Self.myExpiry)
        let saving = Task { await editor.save() }
        await repository.sets.requested()
        let sent = try #require(await repository.log.sets.first)
        #expect(sent.personId == "p_ana")
        #expect(sent.permissions == [
            PermissionInput(permission: .checkin, dayId: nil, sessionId: "se_6", expiresAt: Self.myExpiry),
            PermissionInput(permission: .boxOffice, dayId: nil, sessionId: "se_8", expiresAt: Self.myExpiry),
        ])
        let saved = TeamMember(personId: "p_ana", name: "Ana Torres", isMe: false, grants: Self.ana.grants + [
            TeamGrant(id: "g_new", permission: .boxOffice, dayId: nil, sessionId: "se_8", expiresAt: Self.myExpiry, expired: false, editable: true, grantedBy: "Daniel"),
        ])
        await repository.sets.answer(saved)
        await saving.value
        #expect(model.editing == nil)
        #expect(model.rows[1].grants.map(\.id).contains("g_new"))
    }

    @Test func theExpiryCannotPassMyCoordination() async throws {
        let model = await model()
        model.edit("p_ana")
        let editor = try #require(model.editing)
        #expect(editor.latestExpiry(for: .event) == Self.myExpiry)
        #expect(editor.expiryHint(for: .event) == "Tiene que vencer a más tardar el domingo 13 de diciembre, 11:00 p.m. (cuando vence tu Coordinación).")
        editor.drafts[0].expiresAt = Self.myExpiry.addingTimeInterval(60)
        await editor.save()
        #expect(editor.drafts[0].error == "No puede vencer después que tu permiso de Coordinación (el domingo 13 de diciembre, 11:00 p.m.).")
        // Sin vencimiento tampoco (aunque la fecha que quedó escrita sí cupiera).
        editor.drafts[0].expiresAt = Self.myExpiry
        editor.drafts[0].expires = false
        await editor.save()
        #expect(editor.drafts[0].error?.hasPrefix("No puede vencer después") == true)
        #expect(await repository.log.sets.isEmpty)

        // Una Coordinación que no vence no topa nada.
        me.value = profile([staffEvent("ev_1", grants: [grant(.coordination)], endsOn: CalendarDay(year: 2026, month: 12, day: 13))])
        model.edit("p_ana")
        #expect(try #require(model.editing).latestExpiry(for: .event) == nil)
    }

    @Test func aRepeatedOneIsSaidBeforeSendingAndAnExpiredOneOnlyIfItIsChanged() async throws {
        let model = await model()
        model.edit("p_luis")
        let editor = try #require(model.editing)
        #expect(editor.drafts.first?.expiresAt == doorNow.addingTimeInterval(-60))
        editor.add()
        editor.drafts[1].permission = .boxOffice
        editor.drafts[1].scope = .event
        await editor.save()
        #expect(editor.drafts[0].error == nil, "Uno vencido que no se tocó se manda como llegó: la API no lo revisa")
        #expect(editor.drafts[1].error == "Ese permiso está repetido.")
        #expect(await repository.log.sets.isEmpty)

        // Cambiado (otro alcance) y con su fecha ya pasada: se revisa.
        editor.remove(editor.drafts[1].id)
        editor.drafts[0].scope = .session("se_6")
        await editor.save()
        #expect(editor.drafts[0].error == "La fecha de vencimiento ya pasó: dale otra o quítalo.")
        #expect(await repository.log.sets.isEmpty)
    }

    @Test func theSetIsSentAsItArrivedWithAnExpiredOneAndOneBeyondMyCoordination() async throws {
        // Lo que no se toca va tal cual llegó (vencido, o sin vencimiento aunque mi Coordinación venza): sin rodeos.
        let model = await model()
        model.edit("p_luis")
        let editor = try #require(model.editing)
        let saving = Task { await editor.save() }
        await repository.sets.requested()
        let sent = try #require(await repository.log.sets.first)
        #expect(sent.permissions.first?.expiresAt == doorNow.addingTimeInterval(-60), "El vencido, como llegó")
        await repository.sets.fail(AppError(.offline))
        await saving.value
    }

    @Test func whatTheAPIDoesNotAcceptIsSaidNextToItsPermission() async throws {
        let model = await model()
        model.edit("p_ana")
        let editor = try #require(model.editing)
        let saving = Task { await editor.save() }
        await repository.sets.requested()
        await repository.sets.fail(StaffRejected(message: "Esa función se canceló.", fields: ["input.permissions.0.sessionId": "Esa función se canceló."]))
        await saving.value
        #expect(editor.drafts[0].error == "Esa función se canceló.")
        #expect(editor.problem == nil)
        #expect(model.editing != nil, "Sigue abierta")
    }

    @Test func aSessionCoordinatorOnlyGivesTheirSession() async throws {
        me.value = profile([staffEvent("ev_1", grants: [grant(.coordination, sessionId: "se_6")], endsOn: CalendarDay(year: 2026, month: 12, day: 13))])
        let model = await model()
        #expect(model.scope == "Coordinas: Función del sábado 12 de diciembre, 6:00 p.m..")
        model.edit("p_luis")
        let editor = try #require(model.editing)
        #expect(editor.scopeOptions.map(\.scope).filter { $0 != .event } .contains(.session("se_6")))
        #expect(!editor.scopeOptions.map(\.scope).contains(.session("se_8")))
        #expect(!TeamMemberEditor.options(coordination: [grant(.coordination, sessionId: "se_6")], calendar: model.calendar).contains { $0.scope == .event })
        // Un día alcanza sus funciones.
        let byDay = TeamMemberEditor.options(coordination: [grant(.coordination, dayId: "d_12")], calendar: model.calendar).map(\.scope)
        #expect(byDay.contains(.day("d_12")))
        #expect(byDay.contains(.session("se_6")))
        #expect(!byDay.contains(.day("d_13")))
    }

    @Test func whatTheAPISaysIsEditableIsSentEvenIfTheCalendarDoesNotKnowItsSession() async throws {
        // Coordino un día que el calendario no trae (más de 12 días adelante). Ana tiene Entrada en una función de ese
        // día; la API dice que la puedo cambiar: se manda tal cual (el alcance lo revisa la API).
        let ana = TeamMember(personId: "p_ana", name: "Ana Torres", isMe: false, grants: [
            TeamGrant(id: "g_1", permission: .checkin, dayId: nil, sessionId: "se_30", expiresAt: nil, expired: false, editable: true, grantedBy: "Panel"),
        ])
        let editor = editor(ana, coordination: [grant(.coordination, dayId: "d_30")], repository: repository)
        #expect(editor.drafts.count == 1)
        let saving = Task { await editor.save() }
        await repository.sets.requested()
        #expect(editor.drafts[0].error == nil)
        #expect(await repository.log.sets.first?.permissions == [PermissionInput(permission: .checkin, dayId: nil, sessionId: "se_30", expiresAt: nil)])
        await repository.sets.answer(ana)
        await saving.value
    }

    @Test func someoneWithAPermissionThisVersionDoesNotKnowIsNotEdited() async throws {
        // La API suma un permiso nuevo y dice que lo puedo cambiar: mandar el conjunto sin él lo quitaría.
        let ana = TeamMember(personId: "p_ana", name: "Ana Torres", isMe: false, grants: [
            TeamGrant(id: "g_1", permission: .checkin, dayId: nil, sessionId: nil, expiresAt: nil, expired: false, editable: true, grantedBy: "Panel"),
            TeamGrant(id: "g_2", permission: StaffPermission(apiValue: "greeter"), dayId: nil, sessionId: nil, expiresAt: nil, expired: false, editable: true, grantedBy: "Panel"),
        ])
        let editor = editor(ana, coordination: [grant(.coordination)], repository: repository)
        #expect(editor.needsUpdate)
        #expect(editor.updateNotice == TeamMemberEditor.needsUpdateNotice)
        editor.add()
        editor.remove(editor.drafts[0].id)
        #expect(editor.drafts.count == 1, "No se cambia nada")
        await editor.save()
        #expect(editor.problem == TeamMemberEditor.needsUpdateNotice)
        #expect(await repository.log.sets.isEmpty, "No se manda")

        // Uno que no conozco pero que no puedo cambiar no estorba: la API lo deja como está.
        let other = TeamMember(personId: "p_ana", name: "Ana Torres", isMe: false, grants: [
            TeamGrant(id: "g_1", permission: .checkin, dayId: nil, sessionId: nil, expiresAt: nil, expired: false, editable: true, grantedBy: "Panel"),
            TeamGrant(id: "g_2", permission: StaffPermission(apiValue: "greeter"), dayId: nil, sessionId: nil, expiresAt: nil, expired: false, editable: false, grantedBy: "Panel"),
        ])
        #expect(!self.editor(other, coordination: [grant(.coordination)], repository: repository).needsUpdate)
    }

    @Test func anUntouchedExpiryGoesBackExactlyAsItArrived() async throws {
        // Ana tiene dos permisos que vencen. La API los da como de verdad los da: en la hora de la iglesia y sin
        // milisegundos (uno que el panel dio con milisegundos llega sin ellos: eso solo se arregla en la API).
        let answer = Data("""
        {"data":{"staffPermissions":[{"person":{"id":"p_ana","name":"Ana Torres"},"isMe":false,"grants":[
          {"id":"g_1","permission":"checkin","dayId":null,"sessionId":null,"expiresAt":"2026-12-13T22:00:00-06:00","expired":false,"editable":true,"grantedBy":{"id":"p_x","name":"Panel"}},
          {"id":"g_2","permission":"box_office","dayId":null,"sessionId":null,"expiresAt":"2026-12-13T21:00:00-06:00","expired":false,"editable":true,"grantedBy":{"id":"p_x","name":"Panel"}}]}]}}
        """.utf8)
        let api = RecordingAPI(responding: answer)
        let live = StaffFeature.liveRepository(api: api.client)
        let ana = try #require(try await live.team(eventId: "ev_1").first)
        #expect(ana.grants.map(\.expiresAtText) == ["2026-12-13T22:00:00-06:00", "2026-12-13T21:00:00-06:00"])
        let editor = editor(ana, coordination: [grant(.coordination)], repository: live)
        // Se toca el segundo (una hora antes); el primero no.
        let box = try #require(editor.drafts.firstIndex { $0.permission == .boxOffice })
        editor.drafts[box].expiresAt = editor.drafts[box].expiresAt.addingTimeInterval(-3_600)
        await editor.save()
        let sent = try #require(api.requests.last)
        #expect(sent.operationName == "StaffSetPermissions")
        guard case .object(let input)? = sent.variables["input"], case .array(let permissions)? = input["permissions"] else {
            Issue.record("Sin permisos")
            return
        }
        #expect(permissions == [
            .object(["permission": .string("checkin"), "dayId": .null, "sessionId": .null, "expiresAt": .string("2026-12-13T22:00:00-06:00")]),
            .object(["permission": .string("box_office"), "dayId": .null, "sessionId": .null, "expiresAt": .string("2026-12-14T02:00:00.000Z")]),
        ], "El que no se tocó, tal cual; el que se tocó, con la hora nueva")
    }

    @Test func theTeamThatArrivesWithAnotherSessionIsNotShown() async {
        let gated = GatedTeam(fake, gatesTeam: true)
        let model = await model(repository: gated, opening: false)
        await model.loadCalendar()
        let loading = Task { await model.load() }
        await gated.teams.requested()
        session.switchAccount()
        await gated.teams.answer(Self.team)
        await loading.value
        #expect(model.rows.isEmpty, "El equipo de la otra sesión no se muestra")
    }

    @Test func savingThatAnswersWithAnotherSessionNeitherClosesNorApplies() async throws {
        let model = await model()
        model.edit("p_ana")
        let editor = try #require(model.editing)
        let saving = Task { await editor.save() }
        await repository.sets.requested()
        session.switchAccount()
        let changed = TeamMember(personId: "p_ana", name: "Ana Torres", isMe: false, grants: [])
        await repository.sets.answer(changed)
        await saving.value
        #expect(model.editing != nil, "La respuesta de otra sesión no cierra la hoja")
        #expect(editor.problem == nil)
    }

    @Test func aCancelledTeamLoadIsNotAnError() async {
        let model = await model()
        await fake.setFailure(URLError(.cancelled))
        await model.load()
        #expect(model.problem == nil, "No dice «Sin conexión»")
        #expect(!model.rows.isEmpty)
    }

    @Test func losingCoordinationClosesItAndAnotherSessionDoesNotSeeIt() async {
        let model = await model()
        session.switchAccount()
        #expect(model.rows.isEmpty)
        me.value = profile([staffEvent("ev_1", grants: [grant(.checkin)])])
        #expect(model.closedNotice == "Ya no tienes el permiso de Coordinación en este evento.")
        #expect(model.rows.isEmpty)
    }
}
