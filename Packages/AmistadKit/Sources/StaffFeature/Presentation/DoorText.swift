import AmistadCore
import Foundation

/// Lo que se dice en la puerta, a pantalla completa: corto, para leerse a un brazo de distancia.
enum DoorText {
    typealias Result = ScannerViewModel.Result

    /// Si se pudo revisar en el servidor lo que no está en la lista (o la llave que falta).
    enum Reach: Equatable {
        /// Sin señal.
        case offline
        /// Con red: la lista (o mis permisos) se pusieron al día.
        case checked
        /// Con red, pero no contestó a tiempo (o se dejó de esperar).
        case timedOut

        /// Se decidió sin que el servidor pudiera contestar (sin señal, o no contestó a tiempo): así va `offline` en la
        /// entrada, aunque se confirme o se suba después con red.
        var decidedWithoutServer: Bool { self != .checked }
    }

    /// Pueden pasar: «Boleto válido», con quiénes entran para elegir.
    static func choose(_ decision: DoorDecision) -> Result {
        Result(
            kind: .choose,
            tone: .pass,
            title: decision.ticketCode == nil ? "¿Quiénes entran?" : (decision.ticket?.kind == .pass ? "Pase válido" : "Boleto válido"),
            subtitle: subtitle(decision),
            detail: replacesLater(decision.admissible),
            people: decision.people.map { person in
                Result.Person(id: person.id, name: person.name, note: note(person), selectable: person.canEnter)
            },
            credentials: credentials(decision.admissible),
            registration: decision.registration,
            offersSearch: false
        )
    }

    /// La entrada quedó marcada: «Pasa».
    static func entered(_ decision: DoorDecision, people: [DoorPerson], offline: Bool) -> Result {
        let names = people.map(\.name)
        var lines: [String] = []
        lines.append(people.count == 1 ? "Entrada registrada: \(names[0])." : "Entraron \(people.count): \(names.joined(separator: ", ")).")
        if let later = replacesLater(people) { lines.append(later) }
        if offline { lines.append("Sin señal: se sube cuando vuelva.") }
        return Result(
            kind: .entered,
            tone: .pass,
            title: "Pasa",
            subtitle: subtitle(decision),
            detail: lines.joined(separator: " "),
            people: [],
            credentials: credentials(people),
            registration: decision.registration,
            offersSearch: false
        )
    }

    /// No se pudo escribir en el teléfono.
    static func notSaved(_ decision: DoorDecision) -> Result {
        Result(
            kind: .notSaved,
            tone: .stop,
            title: "No se guardó",
            subtitle: subtitle(decision),
            detail: "No pudimos escribir la entrada en el teléfono (revisa el espacio libre). No quedó marcada.",
            people: [],
            credentials: nil,
            registration: decision.registration,
            offersSearch: false
        )
    }

    /// Acaba de pagar desde «Falta pagar»: «Pagado», mientras se actualiza la lista para marcar su entrada (o porque no
    /// llegó a tiempo). Sin sonido de «no pasa»: pagó.
    static func paid(name: String, updating: Bool) -> Result {
        Result(
            kind: updating ? .paidUpdating : .paidNotUpdated,
            tone: .caution,
            title: "Pagado",
            subtitle: name.isEmpty ? nil : name,
            detail: updating
                ? "Actualizando la lista para marcar la entrada…"
                : "La lista no se actualizó a tiempo y sin ella no se puede marcar la entrada. Revisa la señal y toca «Reintentar», o búscalo a mano en un momento.",
            people: [],
            credentials: nil,
            registration: nil,
            offersSearch: !updating
        )
    }

    /// Lo que no se marca: ya entró, no pasa, falta pagar, no se puede comprobar…
    static func verdict(_ decision: DoorDecision, reach: Reach) -> Result {
        let (tone, title, detail, search): (Result.Tone, String, String, Bool)
        switch decision.verdict {
        case .admit:
            return choose(decision)
        case .alreadyIn:
            (tone, title, detail, search) = (.caution, "Ya entró", alreadyIn(decision.people), false)
        case .reentry:
            let when = decision.people.compactMap { person -> Date? in
                if case .reentry(let at, _) = person.status { return at }
                return nil
            }.min()
            let arrived = when.map { "Llegó a las \(Fmt.time($0)). " } ?? ""
            (tone, title, detail, search) = (.pass, "Ya entró, puede pasar", "\(arrived)Se permite reingreso: no se registra otra entrada.", false)
        case .paymentPending(let due):
            let what = due > 0 ? "Debe \(Fmt.money(due))." : "Su pago está pendiente."
            (tone, title, detail, search) = (.caution, "Falta pagar", "\(what) Que pase a Taquilla antes de entrar.", false)
        case .wrongPlace(let message):
            (tone, title, detail, search) = (.stop, "No pasa", message, false)
        case .void(let message):
            (tone, title, detail, search) = (.stop, "No pasa", message, false)
        case .waitlisted:
            (tone, title, detail, search) = (.stop, "No pasa", "Está en lista de espera, sin lugar.", false)
        case .noTicket:
            (tone, title, detail, search) = (.stop, "No pasa", "No tiene boleto en este registro.", false)
        case .notInRoster:
            // La lista no trae los registros cancelados ni lo que no me toca: no se afirma de más.
            let why = switch reach {
            case .checked:
                "No está en la lista de este evento: puede ser de otro evento, de una función que no te toca o un registro cancelado."
            case .offline:
                "No está en la lista guardada: puede ser de otro evento, un registro cancelado o uno nuevo. Sin señal no se puede revisar en el servidor."
            case .timedOut:
                "No está en la lista guardada y el servidor no contestó a tiempo: puede ser de otro evento, un registro cancelado o uno nuevo."
            }
            (tone, title, detail, search) = (.stop, "No está en la lista", why, true)
        case .forged:
            (tone, title, detail, search) = (.stop, "Código falso", "La firma no coincide: este código no lo hizo Amistad.", false)
        case .unverifiable:
            let why = switch reach {
            case .offline:
                "Este código se firmó con una llave que este teléfono no conoce. Conéctate para actualizar tus permisos."
            case .checked, .timedOut:
                "Este código se firmó con una llave que este teléfono no conoce y el servidor no contestó."
            }
            (tone, title, detail, search) = (.caution, "No se puede comprobar", "\(why) Búscalo a mano.", true)
        case .malformed:
            (tone, title, detail, search) = (.stop, "No es un boleto de Amistad", "Este código no es el de un boleto.", false)
        }
        return Result(
            kind: .verdict,
            tone: tone,
            title: title,
            subtitle: subtitle(decision),
            detail: detail,
            people: decision.people.count > 1 ? decision.people.map {
                Result.Person(id: $0.id, name: $0.name, note: note($0), selectable: false)
            } : [],
            credentials: nil,
            registration: decision.registration,
            offersSearch: search
        )
    }

    // MARK: - Piezas

    /// «Daniel Ramírez · 4 personas · pagado».
    static func subtitle(_ decision: DoorDecision) -> String? {
        guard let registration = decision.registration else { return nil }
        var parts = [registration.contactName.isEmpty ? "Sin nombre" : registration.contactName]
        if decision.people.count > 1 { parts.append(StaffText.people(decision.people.count)) }
        parts.append(StaffText.lowercasedFirst(registration.paymentState.text(amountDueCents: registration.amountDueCents)))
        return parts.joined(separator: " · ")
    }

    /// Lo que se dice de una persona junto a su nombre.
    static func note(_ person: DoorPerson) -> String? {
        switch person.status {
        case .canEnter(let later): return later ? "Otro teléfono la marcó más tarde" : nil
        case .alreadyIn(let at, let by, let here): return "Ya entró a las \(Fmt.time(at))" + (here ? " (en este teléfono)" : by.isEmpty ? "" : " (escaneó \(by))")
        case .reentry(let at, _): return "Ya entró a las \(Fmt.time(at)); puede volver a pasar"
        case .noPlace: return "Ya no tiene lugar"
        case .noTicket: return "Sin boleto"
        }
    }

    /// «Entró a las 5:42 p.m. (escaneó Laura Méndez).» o, con varias, «Entraron 4 personas a las 5:42 p.m.».
    static func alreadyIn(_ people: [DoorPerson]) -> String {
        let entries = people.compactMap { person -> (Date, String, Bool)? in
            if case .alreadyIn(let at, let by, let here) = person.status { return (at, by, here) }
            return nil
        }
        guard let first = entries.min(by: { $0.0 < $1.0 }) else { return "Ya había entrado." }
        let who = first.2 ? "en este teléfono" : first.1.isEmpty ? "desde otro teléfono" : "escaneó \(first.1)"
        if entries.count == 1 {
            return "Entró a las \(Fmt.time(first.0)) (\(who))."
        }
        return "Entraron \(entries.count) personas a las \(Fmt.time(first.0)) (\(who))."
    }

    /// «Primera llegada: entrega gafete y pulsera.»
    static func credentials(_ people: [DoorPerson]) -> String? {
        let kinds = people.flatMap(\.credentials).reduce(into: [CredentialKind]()) { list, kind in
            if !list.contains(kind) { list.append(kind) }
        }
        guard !kinds.isEmpty else { return nil }
        let names = kinds.map { $0.title.lowercased() }
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " y " + names[names.count - 1]
        return "Primera llegada: entrega \(list)."
    }

    /// Ya había una entrada con hora posterior, de otro teléfono: la API se queda con esta, la más temprana.
    static func replacesLater(_ people: [DoorPerson]) -> String? {
        let later = people.contains { $0.status == .canEnter(replacesLater: true) }
        return later ? "Otro teléfono la marcó con una hora posterior; vale esta." : nil
    }
}

/// Lo que se dice de las entradas sin subir fuera del escáner.
public enum ScanText {
    /// Un archivo de entradas que esta versión no pudo leer.
    public static let setAside = "Hay entradas de una versión anterior que no se pudieron leer. No se borran: actualiza la app para subirlas."

    /// Antes de salir de la cuenta. `nil` si no hay.
    public static func unsentBeforeSignOut(_ count: Int, setAside: Bool = false) -> String? {
        guard count > 0 else { return setAside ? Self.setAside : nil }
        let what = count == 1 ? "Tienes 1 entrada marcada sin subir" : "Tienes \(count) entradas marcadas sin subir"
        let unsent = "\(what). No se borra: se sube cuando vuelvas a entrar con esta cuenta y haya señal."
        return setAside ? "\(unsent) \(Self.setAside)" : unsent
    }

    /// Con otra cuenta: hay entradas de alguien más en este teléfono. `nil` si no hay.
    public static func othersUnsent(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        let what = count == 1 ? "Hay 1 entrada sin subir de otra cuenta" : "Hay \(count) entradas sin subir de otra cuenta"
        return "\(what) en este teléfono. Se sube cuando esa cuenta vuelva a entrar."
    }
}
