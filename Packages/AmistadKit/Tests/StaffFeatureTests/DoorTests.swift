import AmistadCore
import Foundation
import Testing
@testable import StaffFeature

// Cada regla de la puerta contra el caso equivalente del servidor (`staff-checkins.service.ts`): por modo, con y sin
// reingreso, por tipo de boleto y por alcance. El comentario de cada prueba dice qué contestaría la API.

/// Las 7:00 p.m. del 12 de diciembre en la iglesia.
let doorNow = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 19)) ?? Date()

/// Las reglas de prueba: dos días (12 y 13), dos funciones el 12 (6 y 8 p.m.) y una cancelada el 13.
func doorRules(
    _ mode: CheckinMode = .singleUse,
    reentry: Bool = false,
    credentials: [CredentialKind] = [],
    points: [String] = ["Puerta 1"]
) -> DoorRules {
    let calendar = ChurchTime.calendar
    func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? Date() }
    return DoorRules(
        eventId: "ev_1",
        startsOn: CalendarDay(year: 2026, month: 12, day: 12),
        endsOn: CalendarDay(year: 2026, month: 12, day: 13),
        checkinMode: mode,
        reentryAllowed: reentry,
        credentials: credentials,
        points: points,
        days: [
            StaffDay(id: "d_12", date: CalendarDay(year: 2026, month: 12, day: 12), startTime: nil, endTime: nil),
            StaffDay(id: "d_13", date: CalendarDay(year: 2026, month: 12, day: 13), startTime: nil, endTime: nil),
        ],
        sessions: [
            StaffSession(id: "se_6", title: nil, startsAt: at(12, 18), endsAt: nil, dayId: "d_12", cancelled: false),
            StaffSession(id: "se_8", title: nil, startsAt: at(12, 20), endsAt: nil, dayId: "d_12", cancelled: false),
            StaffSession(id: "se_x", title: nil, startsAt: at(13, 18), endsAt: nil, dayId: "d_13", cancelled: true),
        ]
    )
}

/// Un registro de prueba con su boleto (por registro, con su huella `hash-<id>`) o pases (`pass-<persona>`).
func doorRegistration(
    _ id: String = "r_1",
    people: Int = 1,
    inactive: Set<Int> = [],
    status: RegistrationStatus = .confirmed,
    sessionId: String? = nil,
    passes: Bool = false,
    ticketStatus: TicketStatus = .active,
    due: Int = 0,
    checkins: [RosterCheckin] = [],
    credentials: [RosterCredential] = []
) -> RosterRegistration {
    let attendees = (0 ..< people).map { RosterAttendee(id: "\(id)_a\($0)", name: "Persona \($0)", isActive: !inactive.contains($0)) }
    let tickets = passes
        ? attendees.map { RosterTicket(id: "t_\($0.id)", kind: .pass, status: ticketStatus, codeHash: "pass-\($0.id)", attendeeId: $0.id) }
        : [RosterTicket(id: "t_\(id)", kind: .ticket, status: ticketStatus, codeHash: "hash-\(id)", attendeeId: nil)]
    return RosterRegistration(
        id: id, status: status, sessionId: sessionId, contactName: "Daniel Ramírez", phoneLast4: nil,
        paymentState: due > 0 ? .pending : .paid, amountDueCents: due, attendees: attendees, tickets: tickets,
        checkins: checkins, credentials: credentials
    )
}

func doorRoster(_ registrations: [RosterRegistration]) -> StoredRoster {
    StoredRoster(eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: registrations, since: doorNow, syncedAt: doorNow, ticketKeys: [])
}

func door(
    _ registrations: [RosterRegistration],
    rules: DoorRules = doorRules(),
    shift: ScanShift = ScanShift(point: "Puerta 1", sessionId: nil),
    grants: [StaffGrant] = [grant(.checkin)],
    marked: [KnownCheckin] = []
) -> Door {
    Door(rules: rules, shift: shift, grants: grants, roster: doorRoster(registrations), marked: marked)
}

/// Un código ya revisado, con la huella que se busca en la lista.
func signed(_ hash: String) -> CodeCheck {
    .signed(TicketCode(Vectors.dev)!, codeHash: hash)
}

func checkin(
    _ attendeeId: String, session: String? = nil, day: String? = nil, at: Date = doorNow.addingTimeInterval(-3_600), by: String = "Laura Méndez",
    mode: CheckinMode? = nil
) -> RosterCheckin {
    RosterCheckin(id: "ci_\(attendeeId)_\(session ?? day ?? "ev")", attendeeId: attendeeId, sessionId: session, dayId: day, point: "Puerta 2", scannedAt: at, scannedBy: by, mode: mode)
}

@Suite("Servidores: la puerta, una sola entrada (single_use)")
struct DoorSingleUseTests {
    @Test func theFirstScanOfAPaidRegistrationLetsEveryActivePersonIn() {
        // API: `accepted` por cada persona activa del registro.
        let decision = door([doorRegistration(people: 3, inactive: [2])]).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .admit)
        #expect(decision.admissible.map(\.id) == ["r_1_a0", "r_1_a1"])
        #expect(decision.people.count == 2, "Con un boleto por registro, vienen las activas")
        #expect(decision.target == CheckinTarget(sessionId: nil, dayId: nil))
        #expect(decision.ticketCode == Vectors.dev)
    }

    @Test func aSecondScanIsADuplicateWithWhoAndWhen() {
        // API: `duplicate` con `firstScannedAt` y `firstScannedBy`.
        let first = doorNow.addingTimeInterval(-600)
        let registration = doorRegistration(checkins: [checkin("r_1_a0", at: first)])
        let decision = door([registration]).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .alreadyIn)
        #expect(decision.people.first?.status == .alreadyIn(at: first, by: "Laura Méndez", here: false))
        #expect(decision.admissible.isEmpty)
    }

    @Test func withReentryASecondScanCanPassWithoutANewEntry() {
        // API: `reentry` («Ya entró; puede volver a pasar»), sin guardar nada.
        let first = doorNow.addingTimeInterval(-600)
        let registration = doorRegistration(checkins: [checkin("r_1_a0", at: first)])
        let decision = door([registration], rules: doorRules(reentry: true)).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .reentry)
        #expect(decision.people.first?.status == .reentry(at: first, by: "Laura Méndez"))
        #expect(decision.admissible.isEmpty)
    }

    @Test func anEarlierScanArrivingLaterReplacesTheStoredOne() {
        // API: gana el escaneo más temprano; el guardado con hora posterior se reemplaza (`replacedLaterScan`).
        let later = doorNow.addingTimeInterval(600)
        let registration = doorRegistration(checkins: [checkin("r_1_a0", at: later)])
        let decision = door([registration]).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .admit)
        #expect(decision.people.first?.status == .canEnter(replacesLater: true))
    }

    @Test func whatThisPhoneMarkedCountsAsAnEntry() {
        let mine = KnownCheckin(
            attendeeId: "r_1_a0", target: CheckinTarget(sessionId: nil, dayId: nil),
            scannedAt: doorNow.addingTimeInterval(-60), scannedBy: "Daniel Ramírez", isMine: true
        )
        let decision = door([doorRegistration()], marked: [mine]).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.people.first?.status == .alreadyIn(at: mine.scannedAt, by: "Daniel Ramírez", here: true))
    }

    @Test func someAlreadyInAndSomeNot() {
        // API: `duplicate` para las que entraron, `accepted` para las demás.
        let registration = doorRegistration(people: 4, checkins: [checkin("r_1_a0"), checkin("r_1_a1")])
        let decision = door([registration]).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .admit)
        #expect(decision.admissible.map(\.id) == ["r_1_a2", "r_1_a3"])
    }

    @Test func anEntryOfAnotherModeDoesNotCount() {
        // La API busca con `c.mode = mode`; sin el modo en la lista, una de función o de día no es de una sola.
        let registration = doorRegistration(checkins: [checkin("r_1_a0", session: "se_6"), checkin("r_1_a0", day: "d_12")])
        #expect(door([registration]).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
    }

    @Test func withTheModeOfEachEntryItCountsByThatMode() {
        // La lista dice con qué modo se guardó cada entrada (`mode`): cuenta la de una sola, traiga lo que traiga.
        let once = doorRegistration(checkins: [checkin("r_1_a0", day: "d_12", mode: .singleUse)])
        #expect(door([once]).check(signed("hash-r_1"), at: doorNow).verdict == .alreadyIn)
        // Y una guardada con otro modo no, aunque no traiga función ni día.
        let other = doorRegistration(checkins: [checkin("r_1_a0", mode: .perDay)])
        #expect(door([other]).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
    }
}

@Suite("Servidores: la puerta, una entrada por función (per_session)")
struct DoorPerSessionTests {
    let rules = doorRules(.perSession)

    @Test func aRegistrationOfTheSessionWhereIScanEnters() {
        let decision = door([doorRegistration(sessionId: "se_6")], rules: rules, shift: ScanShift(point: nil, sessionId: "se_6"))
            .check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .admit)
        #expect(decision.target == CheckinTarget(sessionId: "se_6", dayId: nil))
    }

    @Test func aTicketOfAnotherSessionIsWrongSession() {
        // API: `wrong_session`, «El boleto es de otra función.» (en cualquier modo, si elegí función).
        let decision = door([doorRegistration(sessionId: "se_8")], rules: rules, shift: ScanShift(point: nil, sessionId: "se_6"))
            .check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .wrongPlace("El boleto es de otra función."))
        #expect(decision.admissible.isEmpty)
    }

    @Test func withoutSessionNeitherInTheTicketNorTheShift() {
        // API: `wrong_session`, «Elige la función donde escaneas.»
        let decision = door([doorRegistration()], rules: rules).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .wrongPlace("Elige la función donde escaneas."))
    }

    @Test func aWholeEventTicketCountsInTheShiftSession() {
        let decision = door([doorRegistration()], rules: rules, shift: ScanShift(point: nil, sessionId: "se_8"))
            .check(signed("hash-r_1"), at: doorNow)
        #expect(decision.target == CheckinTarget(sessionId: "se_8", dayId: nil))
        #expect(decision.verdict == .admit)
    }

    @Test func aShiftSessionThatIsNotOfTheEvent() {
        // API: «Esa función no es de este evento.»
        let decision = door([doorRegistration()], rules: rules, shift: ScanShift(point: nil, sessionId: "se_otro")).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .wrongPlace("Esa función no es de este evento."))
    }

    @Test func aDayPermissionCoversTheSessionsOfItsDay() {
        // API: el alcance de una función lleva su día (`scope: { sessionId, dayId: session.day_id }`).
        let shift = ScanShift(point: nil, sessionId: "se_6")
        #expect(door([doorRegistration()], rules: rules, shift: shift, grants: [grant(.checkin, dayId: "d_12")]).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
        #expect(door([doorRegistration()], rules: rules, shift: shift, grants: [grant(.checkin, dayId: "d_13")]).check(signed("hash-r_1"), at: doorNow).verdict
            == .wrongPlace("Tu permiso es para otra función o día."))
    }

    @Test func aCancelledSession() {
        // API: «Esa función se canceló.»
        let decision = door([doorRegistration(sessionId: "se_x")], rules: rules).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .wrongPlace("Esa función se canceló."))
    }

    @Test func anEntryToAnotherSessionDoesNotCountButTheSameDoes() {
        let other = doorRegistration(checkins: [checkin("r_1_a0", session: "se_8")])
        let shift = ScanShift(point: nil, sessionId: "se_6")
        #expect(door([other], rules: rules, shift: shift).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
        let same = doorRegistration(checkins: [checkin("r_1_a0", session: "se_6")])
        #expect(door([same], rules: rules, shift: shift).check(signed("hash-r_1"), at: doorNow).verdict == .alreadyIn)
        #expect(door([same], rules: doorRules(.perSession, reentry: true), shift: shift).check(signed("hash-r_1"), at: doorNow).verdict == .reentry)
    }
}

@Suite("Servidores: la puerta, una entrada por día (per_day)")
struct DoorPerDayTests {
    let rules = doorRules(.perDay)

    @Test func anEntrySavedWithAnotherModeDoesNotCount() {
        // Como la API (`c.mode`): una entrada guardada con «una sola» no cuenta en un evento por día, aunque no traiga día.
        let once = doorRegistration(checkins: [checkin("r_1_a0", mode: .singleUse)])
        #expect(door([once], rules: rules).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
        let today = doorRegistration(checkins: [checkin("r_1_a0", day: "d_12", mode: .perDay)])
        #expect(door([today], rules: rules).check(signed("hash-r_1"), at: doorNow).verdict == .alreadyIn)
    }

    @Test func theDayComesFromTheChurchDateOfTheScan() {
        let decision = door([doorRegistration()], rules: rules).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.target == CheckinTarget(sessionId: nil, dayId: "d_12"))
        let tomorrow = doorNow.addingTimeInterval(24 * 3_600)
        #expect(door([doorRegistration()], rules: rules).check(signed("hash-r_1"), at: tomorrow).target == CheckinTarget(sessionId: nil, dayId: "d_13"))
    }

    @Test func aDayThatIsNotOfTheEvent() {
        // API: «Hoy no es día del evento.»
        let later = doorNow.addingTimeInterval(3 * 24 * 3_600)
        #expect(door([doorRegistration()], rules: rules).check(signed("hash-r_1"), at: later).verdict == .wrongPlace("Hoy no es día del evento."))
    }

    @Test func aTicketOfASessionOnAnotherDay() {
        // API: «El boleto es de otro día.»
        let tomorrow = doorNow.addingTimeInterval(24 * 3_600)
        let decision = door([doorRegistration(sessionId: "se_6")], rules: rules).check(signed("hash-r_1"), at: tomorrow)
        #expect(decision.verdict == .wrongPlace("El boleto es de otro día."))
    }

    @Test func aTicketOfASessionTheRulesDoNotKnowNeverPasses() {
        // Las reglas traen las funciones de ayer a hoy + 12 dentro de mi alcance: la de otra fecha (o fuera de mi alcance)
        // no se conoce. No se sabe su día ni si se canceló: nunca «Pasa», en ningún modo.
        let registration = doorRegistration(sessionId: "se_de_antier")
        for mode in [CheckinMode.perDay, .singleUse, .perSession] {
            let decision = door([registration], rules: doorRules(mode)).check(signed("hash-r_1"), at: doorNow)
            #expect(decision.verdict == .wrongPlace("El boleto es de otro día o función."), "\(mode)")
            #expect(decision.admissible.isEmpty)
        }
    }

    @Test func yesterdaysEntryDoesNotCountTodaysDoes() {
        let yesterday = doorRegistration(checkins: [checkin("r_1_a0", day: "d_12", at: doorNow)])
        let tomorrow = doorNow.addingTimeInterval(24 * 3_600)
        #expect(door([yesterday], rules: rules).check(signed("hash-r_1"), at: tomorrow).verdict == .admit)
        let today = doorRegistration(checkins: [checkin("r_1_a0", day: "d_12")])
        #expect(door([today], rules: rules).check(signed("hash-r_1"), at: doorNow).verdict == .alreadyIn)
        // Con reingreso: «Ya llegó hoy, puede pasar».
        #expect(door([today], rules: doorRules(.perDay, reentry: true)).check(signed("hash-r_1"), at: doorNow).verdict == .reentry)
    }
}

@Suite("Servidores: la puerta, mi alcance")
struct DoorScopeTests {
    @Test func aDayPermissionCoversItsDayOnly() {
        // API: `canStaff` con el día de la hora del escaneo.
        let grants = [grant(.checkin, dayId: "d_12")]
        #expect(door([doorRegistration()], rules: doorRules(.perDay), grants: grants).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
        let tomorrow = doorNow.addingTimeInterval(24 * 3_600)
        #expect(door([doorRegistration()], rules: doorRules(.perDay), grants: grants).check(signed("hash-r_1"), at: tomorrow).verdict
            == .wrongPlace("Tu permiso es para otra función o día."))
    }

    @Test func aSessionPermissionNeedsThatSession() {
        let grants = [grant(.checkin, sessionId: "se_6")]
        // Registro de la función: alcanza.
        #expect(door([doorRegistration(sessionId: "se_6")], grants: grants).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
        // De otra función: no.
        #expect(door([doorRegistration(sessionId: "se_8")], grants: grants).check(signed("hash-r_1"), at: doorNow).verdict
            == .wrongPlace("Tu permiso es para otra función o día."))
        // Para todo el evento, solo si el turno es de mi función.
        #expect(door([doorRegistration()], grants: grants).check(signed("hash-r_1"), at: doorNow).verdict
            == .wrongPlace("Tu permiso es para otra función o día."))
        #expect(door([doorRegistration()], shift: ScanShift(point: nil, sessionId: "se_6"), grants: grants)
            .check(signed("hash-r_1"), at: doorNow).verdict == .admit)
    }

    @Test func aDayPermissionCoversTheSessionsOfThatDay() {
        let grants = [grant(.checkin, dayId: "d_12")]
        #expect(door([doorRegistration(sessionId: "se_8")], grants: grants).check(signed("hash-r_1"), at: doorNow).verdict == .admit)
        #expect(door([doorRegistration(sessionId: "se_x")], grants: grants).check(signed("hash-r_1"), at: doorNow).verdict
            == .wrongPlace("Tu permiso es para otra función o día."))
    }

    @Test func noPermissionAtAll() {
        #expect(door([doorRegistration()], grants: []).check(signed("hash-r_1"), at: doorNow).verdict
            == .wrongPlace("Tu permiso es para otra función o día."))
    }

    @Test func placeAndScopeComeBeforeTheRegistration() {
        // API: «Place and scope first»: un registro cancelado de otra función dice «otra función».
        let decision = door([doorRegistration(status: .cancelled, sessionId: "se_8")], shift: ScanShift(point: nil, sessionId: "se_6"))
            .check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .wrongPlace("El boleto es de otra función."))
    }
}

@Suite("Servidores: la puerta, el registro, el boleto y el pago")
struct DoorRegistrationTests {
    @Test func cancelledExpiredVoidPaymentAndWaitlistInTheOrderOfTheAPI() {
        let check = { (registration: RosterRegistration) in door([registration]).check(signed("hash-r_1"), at: doorNow).verdict }
        #expect(check(doorRegistration(status: .cancelled, ticketStatus: .void)) == .void("Registro cancelado."))
        #expect(check(doorRegistration(status: .expired)) == .void("El registro venció."))
        #expect(check(doorRegistration(status: .pendingPayment, ticketStatus: .void, due: 10_000)) == .void("Boleto anulado."))
        #expect(check(doorRegistration(status: .pendingPayment, due: 10_000)) == .paymentPending(amountDueCents: 10_000))
        #expect(check(doorRegistration(status: .waitlisted)) == .waitlisted)
        #expect(check(doorRegistration(status: .unknown)) == .waitlisted, "La API: lo que no es confirmado no tiene lugar")
    }

    @Test func aTicketWhosePeopleAreAllGone() {
        // API: `void`, «Nadie en este registro tiene lugar.»
        let decision = door([doorRegistration(people: 2, inactive: [0, 1])]).check(signed("hash-r_1"), at: doorNow)
        #expect(decision.verdict == .void("Nadie en este registro tiene lugar."))
    }

    @Test func aPassIsItsOwnersOnly() {
        // API: un pase lleva a su dueño; si ya no tiene lugar, `void` «Esa persona ya no tiene lugar.»
        let registration = doorRegistration(people: 3, inactive: [1], passes: true)
        let owner = door([registration]).check(signed("pass-r_1_a0"), at: doorNow)
        #expect(owner.verdict == .admit)
        #expect(owner.people.map(\.id) == ["r_1_a0"])
        #expect(owner.ticket?.kind == .pass)
        let gone = door([registration]).check(signed("pass-r_1_a1"), at: doorNow)
        #expect(gone.verdict == .void("Esa persona ya no tiene lugar."))
        #expect(gone.people.first?.status == .noPlace)
    }

    @Test func aPassOfAVoidedTicket() {
        #expect(door([doorRegistration(passes: true, ticketStatus: .void)]).check(signed("pass-r_1_a0"), at: doorNow).verdict == .void("Boleto anulado."))
    }

    @Test func whatIsNotInTheList() {
        let door = door([doorRegistration()])
        #expect(door.check(signed("otra-huella"), at: doorNow).verdict == .notInRoster)
        #expect(door.check(.forged, at: doorNow).verdict == .forged)
        #expect(door.check(.unknownKey("k9"), at: doorNow).verdict == .unverifiable(keyId: "k9"))
        #expect(door.check(.malformed, at: doorNow).verdict == .malformed)
        #expect(door.check(.malformed, at: doorNow).admissible.isEmpty)
    }

    @Test func theFirstArrivalSaysWhatToHandOut() {
        // API: la primera llegada anota las credenciales del evento (menos las que ya tiene).
        let rules = doorRules(credentials: [.badge, .wristband])
        let fresh = door([doorRegistration()], rules: rules).check(signed("hash-r_1"), at: doorNow)
        #expect(fresh.admissible.first?.credentials == [.badge, .wristband])
        let handed = doorRegistration(credentials: [RosterCredential(attendeeId: "r_1_a0", kind: .badge, deliveredAt: doorNow)])
        #expect(door([handed], rules: rules).check(signed("hash-r_1"), at: doorNow).admissible.first?.credentials == [.wristband])
        let mine = KnownCheckin(attendeeId: "r_1_a0", target: CheckinTarget(sessionId: "se_6", dayId: nil), scannedAt: doorNow, scannedBy: "", isMine: true)
        #expect(door([doorRegistration()], rules: rules, marked: [mine]).check(signed("hash-r_1"), at: doorNow).admissible.first?.credentials == [])
    }
}

@Suite("Servidores: la puerta, a mano")
struct DoorManualTests {
    @Test func theChosenPeopleOfARegistration() {
        // API: `attendeeIds` sin código; las mismas reglas, sin revisar el boleto escaneado.
        let decision = door([doorRegistration(people: 3)]).check(doorRegistration(people: 3), attendeeIds: ["r_1_a1"], at: doorNow)
        #expect(decision.verdict == .admit)
        #expect(decision.admissible.map(\.id) == ["r_1_a1"])
        #expect(decision.ticketCode == nil)
        #expect(decision.ticket == nil)
    }

    @Test func withoutAnActiveTicketThereIsNoEntry() {
        // API: «Esa persona no tiene boleto.» (`unknown`).
        let registration = doorRegistration(ticketStatus: .void)
        #expect(door([registration]).check(registration, attendeeIds: ["r_1_a0"], at: doorNow).verdict == .noTicket)
    }

    @Test func nobodyChosen() {
        let registration = doorRegistration(people: 2)
        #expect(door([registration]).check(registration, attendeeIds: [], at: doorNow).verdict == .void("Nadie en este registro tiene lugar."))
    }

    @Test func theEntriesTheSearchBringsCountEvenIfTheListDoesNotHaveThemYet() {
        // Otro teléfono ya la marcó; la búsqueda en el servidor trae el registro con su entrada, la lista guardada no.
        let listed = doorRegistration()
        let searched = doorRegistration(checkins: [checkin("r_1_a0", at: doorNow.addingTimeInterval(-300))])
        let decision = door([listed]).check(searched, attendeeIds: ["r_1_a0"], at: doorNow)
        #expect(decision.verdict == .alreadyIn)
        #expect(decision.people.first?.status == .alreadyIn(at: doorNow.addingTimeInterval(-300), by: "Laura Méndez", here: false))
        // Si la lista ya la tiene, no cuenta dos veces (la misma entrada).
        let both = door([searched]).check(searched, attendeeIds: ["r_1_a0"], at: doorNow)
        #expect(both.verdict == .alreadyIn)
    }

    @Test func manualFollowsTheSameRules() {
        let registration = doorRegistration(status: .pendingPayment, due: 5_000)
        #expect(door([registration]).check(registration, attendeeIds: ["r_1_a0"], at: doorNow).verdict == .paymentPending(amountDueCents: 5_000))
    }
}
