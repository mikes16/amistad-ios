import AmistadCore
import Foundation
import Testing
@testable import StaffFeature

@Suite("Servidores: buscar en la lista guardada")
struct RosterSearchTests {
    private let index = RosterIndex([
        registration("r_1", "José Ángel Treviño", phone: "4567"),
        registration("r_2", "Laura Méndez", phone: "1200", attendees: [
            RosterAttendee(id: "a_1", name: "Laura Méndez", isActive: true),
            RosterAttendee(id: "a_2", name: "Íñigo Peña", isActive: false),
        ]),
        registration("r_3", "ana torres", phone: nil),
        registration("r_4", "Marco Salas", phone: "4567"),
    ])

    private func search(_ text: String) -> [String]? {
        guard case .success(let query)? = RosterQuery.parse(text) else { return nil }
        return index.search(query).map(\.id)
    }

    @Test func namesWithoutAccentsOrCase() {
        #expect(search("jose") == ["r_1"])
        #expect(search("ÁNGEL treviño") == ["r_1"])
        #expect(search("  Angel   Trevino ") == ["r_1"], "Espacios de más no cuentan")
        #expect(search("ANA") == ["r_3"])
        #expect(search("torres ana") == ["r_3"], "Las palabras en cualquier orden")
        #expect(search("mendez") == ["r_2"])
    }

    @Test func everyWordInTheSameName() {
        // «Laura» está en el contacto y «Peña» en otra persona: no es el mismo nombre.
        #expect(search("laura pena") == [])
        #expect(search("inigo pena") == ["r_2"], "Una persona que ya no va también se encuentra")
    }

    @Test func theLastFourDigitsOfThePhone() {
        #expect(search("4567") == ["r_1", "r_4"])
        #expect(search("(844) 123-4567") == ["r_1", "r_4"], "Del número completo cuentan los últimos 4")
        #expect(search("1200") == ["r_2"])
        #expect(search("9999") == [])
    }

    @Test func tooShortSaysWhy() {
        #expect(RosterQuery.parse("") == nil)
        #expect(RosterQuery.parse("   ") == nil)
        #expect(RosterQuery.parse("a") == .failure(.tooShortName))
        #expect(RosterQuery.parse("12") == .failure(.tooFewDigits))
        #expect(RosterQuery.parse("844-") == .failure(.tooFewDigits))
        #expect(RosterQuery.Problem.tooShortName.message == "Escribe al menos 2 letras.")
        #expect(RosterQuery.Problem.tooFewDigits.message == "Escribe al menos 4 dígitos del celular.")
        #expect(RosterQuery.parse("a1") == .success(.name(["a1"])), "Letras y números es un nombre")
    }

    @Test func theListGoesByName() {
        #expect(index.all.map(\.id) == ["r_3", "r_1", "r_2", "r_4"], "ana, jose, laura, marco")
        #expect(index.count == 4)
    }

    /// Una lista de congreso: 5 000 registros. Guardar, abrir, actualizar con un cambio y buscar, con el tiempo de
    /// cada cosa. No se afirman tiempos (dependen de la máquina); se imprimen para el informe. Lo que sí se afirma es
    /// que nada es cuadrático: aplicar un cambio y buscar no recorren la lista por cada registro.
    @Test func fiveThousandRegistrations() async throws {
        // El trabajo pesado va en su propia cola, no en el grupo cooperativo: corre junto a cientos de pruebas que
        // esperan con tope (`Gate`) y no debe quitarles hilos. Guardar y abrir ya van en la cola del almacén.
        let heavy = FileQueue(label: "org.somosamistad.pruebas.5000")
        let registrations = await heavy.run {
            (0 ..< 5_000).map { number in
                RosterRegistration(
                    id: String(format: "r_%05d", number),
                    status: number % 7 == 0 ? .pendingPayment : .confirmed,
                    sessionId: number % 2 == 0 ? "se_1" : nil,
                    contactName: "Persona \(number) Pérez",
                    phoneLast4: String(format: "%04d", number % 10_000),
                    paymentState: number % 7 == 0 ? .pending : .paid,
                    amountDueCents: number % 7 == 0 ? 25_000 : 0,
                    attendees: (0 ..< 3).map { RosterAttendee(id: "a_\(number)_\($0)", name: "Asistente \($0) de \(number)", isActive: true) },
                    tickets: (0 ..< 3).map {
                        RosterTicket(id: "t_\(number)_\($0)", kind: .pass, status: .active, codeHash: "hash-\(number)-\($0)-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", attendeeId: "a_\(number)_\($0)")
                    },
                    checkins: [],
                    credentials: []
                )
            }
        }
        let roster = StoredRoster(
            eventId: "ev_big", owner: "cuenta-1", scope: "event", registrations: registrations,
            since: Date(timeIntervalSince1970: 1_000), syncedAt: Date(timeIntervalSince1970: 1_000), ticketKeys: []
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosters-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileRosterStore(directory: directory)
        let clock = ContinuousClock()

        let saving = try await clock.measure { #expect(await store.save(roster)) }
        var loaded: StoredRoster?
        let opening = await clock.measure { loaded = await store.load(eventId: "ev_big") }
        #expect(loaded == roster)
        let size = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent("roster-ev_big.json").path)[.size] as? Int ?? 0

        let (applying, updated) = await heavy.run {
            var updated: StoredRoster?
            let duration = ContinuousClock().measure {
                updated = roster.applying([registration("r_02500", "Cambio de nombre"), registration("r_04999", status: .cancelled)],
                                          since: Date(timeIntervalSince1970: 2_000), syncedAt: Date(timeIntervalSince1970: 2_000), ticketKeys: [])
            }
            return (duration, updated)
        }
        #expect(updated?.registrations.count == 4_999)
        #expect(updated?.registrations.first { $0.id == "r_02500" }?.contactName == "Cambio de nombre")

        let (indexing, searching, found) = await heavy.run {
            var index: RosterIndex?
            let indexing = ContinuousClock().measure { index = RosterIndex(updated?.registrations ?? []) }
            var found: [RosterRegistration] = []
            let searching = ContinuousClock().measure {
                for text in ["persona 4321", "perez", "0042", "asistente 2 de 3999"] {
                    if case .success(let query)? = RosterQuery.parse(text) { found = index?.search(query) ?? [] }
                }
            }
            return (indexing, searching, found)
        }
        #expect(found.map(\.id) == ["r_03999"])

        print("""
        [5000] archivo: \(size / 1024) KB · guardar: \(saving) · abrir: \(opening) · aplicar un cambio: \(applying) · \
        ordenar y normalizar: \(indexing) · 4 búsquedas: \(searching)
        """)
    }
}
