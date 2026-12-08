import AmistadCore
import Foundation

/// Los cobros sin confirmar, en archivos: uno por cuenta y evento (`charge-<evento>-<cuenta>.json`, con la llave de la
/// cuenta en hexadecimal).
///
/// Como los otros almacenes: se escribe con `ProtectedFiles` (de una vez, protegido hasta el primer desbloqueo y fuera
/// de los respaldos), lleva la llave de la cuenta dueña y las fechas en milisegundos enteros, y lee y escribe en su
/// propia cola (`FileQueue`). **Un archivo que no se entiende no se borra ni se ignora**: puede ser un cobro sin
/// confirmar, así que se entrega como `unreadable` (bloquea cobrar en ese evento hasta que se revise en el panel y se
/// descarte a mano). Uno que existe y no se pudo leer ahora (antes del primer desbloqueo, un error del disco) tampoco
/// es «no hay»: se entrega como `unavailable` y se vuelve a intentar. Uno que deja un borrado que no pudo quitar el
/// archivo (`{}`) no trae nada.
final class FilePendingChargeStore: PendingChargeStore, @unchecked Sendable {
    private let files: ProtectedFiles
    private let queue = FileQueue(label: "org.somosamistad.staff.charges")

    init(files: ProtectedFiles) {
        self.files = files
    }

    func load(owner: String, eventId: String) async -> SavedCharge {
        await queue.run {
            guard let file = self.file(owner: owner, eventId: eventId), self.files.exists(file) else { return .none }
            guard let data = self.files.read(file) else { return .unavailable }
            if ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?.isEmpty == true { return .none }
            guard let stored = try? JSONDecoder().decode(StoredChargeDTO.self, from: data),
                  stored.version == StoredChargeDTO.currentVersion,
                  let charge = stored.toDomain(),
                  charge.owner == owner, charge.eventId == eventId else { return .unreadable }
            return .charge(charge)
        }
    }

    func eventIds(owner: String) async -> [String] {
        await queue.run {
            guard !owner.isEmpty else { return [] }
            let suffix = "-" + Self.hex(owner) + ".json"
            let names = (try? FileManager.default.contentsOfDirectory(atPath: self.files.directory.path)) ?? []
            return names.filter { $0.hasPrefix("charge-") && $0.hasSuffix(suffix) }
                .map { String($0.dropFirst("charge-".count).dropLast(suffix.count)) }
                .filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy { Self.allowed.contains($0) } }
                .sorted()
        }
    }

    func owners() async -> [String] {
        await queue.run {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: self.files.directory.path)) ?? []
            let owners = names.compactMap { name -> String? in
                guard name.hasPrefix("charge-"), name.hasSuffix(".json") else { return nil }
                // La cuenta va al final, en hexadecimal (sin guiones): lo de después del último guion.
                guard let hex = name.dropLast(".json".count).split(separator: "-").last else { return nil }
                return Self.unhex(String(hex))
            }
            return Array(Set(owners)).sorted()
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
        return files.url("charge-\(eventId)-\(Self.hex(owner)).json")
    }

    /// La llave de la cuenta a partir de su nombre en hexadecimal; `nil` si no es uno.
    private static func unhex(_ text: String) -> String? {
        guard !text.isEmpty, text.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    /// La llave de la cuenta en hexadecimal: un nombre de archivo seguro, sea cual sea.
    private static func hex(_ text: String) -> String {
        Data(text.utf8).map { String(format: "%02x", $0) }.joined()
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
    let lastSentAt: Int64?
    let seenAt: Int64?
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
        lastSentAt = charge.lastSentAt.millisecondsSince1970
        seenAt = charge.seenAt.millisecondsSince1970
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
            owner: owner, eventId: eventId, key: key, content: content, sentAt: Date(milliseconds: sentAt),
            lastSentAt: lastSentAt.map(Date.init(milliseconds:)), seenAt: seenAt.map(Date.init(milliseconds:)), attempts: attempts,
            keyConflict: keyConflict
        )
    }
}
