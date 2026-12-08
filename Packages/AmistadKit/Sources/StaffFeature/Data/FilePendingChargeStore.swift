import AmistadCore
import Foundation

/// Los cobros sin confirmar, en archivos: uno por cuenta y evento (`charge-<evento>-<cuenta>.json`, con la llave de la
/// cuenta en hexadecimal).
///
/// Como los otros almacenes: se escribe con `ProtectedFiles` (de una vez, protegido hasta el primer desbloqueo y fuera
/// de los respaldos), lleva la llave de la cuenta dueña y las fechas en milisegundos enteros, y lee y escribe en su
/// propia cola (`FileQueue`). **Un archivo que no se entiende no se borra ni se ignora**: puede ser un cobro sin
/// confirmar, así que se entrega como `unreadable` (bloquea cobrar en ese evento hasta que se revise en el panel y se
/// descarte a mano). Uno que deja un borrado que no pudo quitar el archivo (`{}`) no trae nada.
final class FilePendingChargeStore: PendingChargeStore, @unchecked Sendable {
    private let files: ProtectedFiles
    private let queue = FileQueue(label: "org.somosamistad.staff.charges")

    init(files: ProtectedFiles) {
        self.files = files
    }

    func load(owner: String, eventId: String) async -> SavedCharge {
        await queue.run {
            guard let file = self.file(owner: owner, eventId: eventId) else { return .none }
            guard let data = self.files.read(file) else { return .none }
            if ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?.isEmpty == true { return .none }
            guard let stored = try? JSONDecoder().decode(StoredChargeDTO.self, from: data),
                  stored.version == StoredChargeDTO.currentVersion,
                  let charge = stored.toDomain(),
                  charge.owner == owner, charge.eventId == eventId else { return .unreadable }
            return .charge(charge)
        }
    }

    func save(_ charge: PendingCharge) async -> Bool {
        await queue.run {
            guard let file = self.file(owner: charge.owner, eventId: charge.eventId),
                  let data = try? JSONEncoder().encode(StoredChargeDTO(charge)) else { return false }
            do {
                try self.files.write(data, to: file)
                return true
            } catch {
                // Sin espacio o sin permiso: el anterior se queda (la escritura es atómica).
                return false
            }
        }
    }

    func remove(owner: String, eventId: String) async -> Bool {
        await queue.run {
            guard let file = self.file(owner: owner, eventId: eventId) else { return true }
            return self.files.remove(file, leaving: Data("{}".utf8))
        }
    }

    // MARK: - Nombres

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    /// El archivo de una cuenta en un evento. `nil` si el id del evento no es un nombre seguro (los de la API son UUID)
    /// o no hay cuenta.
    private func file(owner: String, eventId: String) -> URL? {
        guard !owner.isEmpty, !eventId.isEmpty, eventId.unicodeScalars.allSatisfy({ Self.allowed.contains($0) }) else { return nil }
        let hex = Data(owner.utf8).map { String(format: "%02x", $0) }.joined()
        return files.url("charge-\(eventId)-\(hex).json")
    }
}

/// Un cobro sin confirmar como se guarda: exactamente lo que se mandó, con su llave.
struct StoredChargeDTO: Codable, Sendable {
    static let currentVersion = 1

    let version: Int
    let owner: String
    let eventId: String
    let key: String
    /// Milisegundos desde 1970.
    let sentAt: Int64
    let attempts: Int
    let keyConflict: Bool
    /// `sale` o `payment`.
    let kind: String
    let sale: SavedSale?
    let payment: SavedPayment?

    struct SavedPerson: Codable, Sendable {
        let name: String
        let birthDate: String?
        let phone: String?
    }

    struct SavedMethod: Codable, Sendable {
        let method: String
        let reference: String?
    }

    struct SavedSale: Codable, Sendable {
        let sessionId: String?
        let people: [SavedPerson]
        let expectedTotalCents: Int
        let payment: SavedMethod
    }

    struct SavedPayment: Codable, Sendable {
        let registrationId: String
        let amountCents: Int
        let payment: SavedMethod
        let names: [String]
    }

    init(_ charge: PendingCharge) {
        version = Self.currentVersion
        owner = charge.owner
        eventId = charge.eventId
        key = charge.key.uuidString.lowercased()
        sentAt = charge.sentAt.millisecondsSince1970
        attempts = charge.attempts
        keyConflict = charge.keyConflict
        let method = SavedMethod(method: charge.payment.method.rawValue, reference: charge.payment.reference)
        switch charge.content {
        case .sale(let request, let total, _):
            kind = "sale"
            sale = SavedSale(
                sessionId: request.sessionId,
                people: request.people.map { SavedPerson(name: $0.name, birthDate: $0.birthDate?.iso, phone: $0.phone) },
                expectedTotalCents: total,
                payment: method
            )
            payment = nil
        case .payment(let request, let names):
            kind = "payment"
            sale = nil
            payment = SavedPayment(registrationId: request.registrationId, amountCents: request.amountCents, payment: method, names: names)
        }
    }

    /// `nil` si falta algo o trae algo que esta versión no conoce: no se adivina lo que se mandó.
    func toDomain() -> PendingCharge? {
        guard let key = UUID(uuidString: key) else { return nil }
        func method(_ saved: SavedMethod) -> DoorPaymentInput? {
            let method = PaymentMethod(apiValue: saved.method)
            guard method != .unknown else { return nil }
            return DoorPaymentInput(method: method, reference: saved.reference)
        }
        let content: PendingCharge.Content
        switch kind {
        case "sale":
            guard let sale, let payment = method(sale.payment) else { return nil }
            var people: [WalkIn] = []
            for person in sale.people {
                var birthDate: CalendarDay?
                if let text = person.birthDate {
                    guard let day = CalendarDay(iso: text) else { return nil }
                    birthDate = day
                }
                people.append(WalkIn(name: person.name, birthDate: birthDate, phone: person.phone))
            }
            content = .sale(
                BoxOfficeRequest(eventId: eventId, sessionId: sale.sessionId, people: people),
                expectedTotalCents: sale.expectedTotalCents,
                payment: payment
            )
        case "payment":
            guard let saved = payment, let input = method(saved.payment) else { return nil }
            content = .payment(
                PaymentRequest(eventId: eventId, registrationId: saved.registrationId, amountCents: saved.amountCents, payment: input),
                names: saved.names
            )
        default:
            return nil
        }
        return PendingCharge(
            owner: owner, eventId: eventId, key: key, content: content, sentAt: Date(milliseconds: sentAt), attempts: attempts,
            keyConflict: keyConflict
        )
    }
}
