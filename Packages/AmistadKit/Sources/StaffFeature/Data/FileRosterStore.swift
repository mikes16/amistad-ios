import AmistadCore
import Foundation

/// Las listas de asistentes guardadas en archivos del teléfono, una por evento (`roster-<evento>.json`).
///
/// Cada archivo se escribe de una vez (`.atomic`: aparte y luego reemplaza, así una escritura que se corta deja la
/// anterior), protegido hasta el primer desbloqueo y fuera de los respaldos de iCloud, y lleva la llave de la cuenta
/// dueña. Solo guarda, lee y borra: qué se guarda, a quién se entrega y cuándo se borra lo decide `OfflineRosters`.
/// La app le da la carpeta (`Application Support/Rosters`); las pruebas, una temporal.
actor FileRosterStore: RosterStore {
    private let directory: URL
    private let removeItem: @Sendable (URL) throws -> Void
    private let writeData: @Sendable (Data, URL) throws -> Void

    /// - Parameters:
    ///   - removeItem: cómo se quita un archivo. Las pruebas lo hacen fallar, como cuando el sistema no deja.
    ///   - writeData: cómo se escribe un archivo. Las pruebas lo hacen fallar (sin espacio).
    init(
        directory: URL,
        removeItem: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
        writeData: @escaping @Sendable (Data, URL) throws -> Void = { data, url in
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    ) {
        self.directory = directory
        self.removeItem = removeItem
        self.writeData = writeData
    }

    func load(eventId: String) async -> StoredRoster? {
        guard let file = file(for: eventId), let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let stored = try? decoder.decode(StoredRosterDTO.self, from: data),
           stored.version == StoredRosterDTO.currentVersion,
           let roster = stored.toDomain(),
           roster.eventId == eventId {
            return roster
        }
        // De otra versión, sin dueño, cortado o que no se entiende: no se entrega y se quita.
        _ = remove(file)
        return nil
    }

    func save(_ roster: StoredRoster) async -> Bool {
        guard let file = file(for: roster.eventId) else { return false }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            let data = try encoder.encode(StoredRosterDTO(roster))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            excludeFromBackup(directory)
            try writeData(data, file)
            excludeFromBackup(file)
            return true
        } catch {
            // Sin espacio o sin permiso: la anterior se queda (la escritura es atómica); la siguiente sincronización
            // lo vuelve a intentar.
            return false
        }
    }

    func remove(eventId: String) async -> Bool {
        guard let file = file(for: eventId) else { return true }
        return remove(file)
    }

    func eventIds() async -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            guard name.hasPrefix(Self.prefix), name.hasSuffix(Self.suffix) else { return nil }
            return String(name.dropFirst(Self.prefix.count).dropLast(Self.suffix.count))
        }.sorted()
    }

    // MARK: - Privado

    private static let prefix = "roster-"
    private static let suffix = ".json"
    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    /// El archivo de un evento. `nil` si el id no es un nombre de archivo seguro (los de la API son UUID).
    private func file(for eventId: String) -> URL? {
        guard !eventId.isEmpty, eventId.unicodeScalars.allSatisfy({ Self.allowed.contains($0) }) else { return nil }
        return directory.appendingPathComponent(Self.prefix + eventId + Self.suffix)
    }

    /// Quita el archivo. Si no se puede, escribe encima uno sin dueño, que nadie lee. `false` si no se pudo ninguna
    /// de las dos (`OfflineRosters` lo vuelve a intentar).
    private func remove(_ file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        do {
            try removeItem(file)
            return true
        } catch {
            return (try? Data("{}".utf8).write(to: file)) != nil
        }
    }

    private func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

/// Lo que se escribe en el archivo de un evento.
struct StoredRosterDTO: Codable, Sendable {
    static let currentVersion = 1

    let version: Int
    let eventId: String
    let owner: String
    let scope: String
    let since: Date
    let syncedAt: Date
    let ticketKeys: [Key]
    let registrations: [Registration]

    struct Key: Codable, Sendable {
        let keyId: String
        let algorithm: String
        let publicKey: String
        let pem: String
        let current: Bool
    }

    struct Registration: Codable, Sendable {
        let id: String
        let status: String
        let sessionId: String?
        let contactName: String
        let phoneLast4: String?
        let paymentState: String
        let amountDueCents: Int
        let attendees: [Attendee]
        let tickets: [Ticket]
        let checkins: [Checkin]
        let credentials: [Credential]
    }

    struct Attendee: Codable, Sendable {
        let id: String
        let name: String
        let active: Bool
    }

    struct Ticket: Codable, Sendable {
        let id: String
        let kind: String
        let status: String
        let codeHash: String
        let attendeeId: String?
    }

    struct Checkin: Codable, Sendable {
        let id: String
        let attendeeId: String
        let sessionId: String?
        let dayId: String?
        let point: String?
        let scannedAt: Date
        let scannedBy: String
    }

    struct Credential: Codable, Sendable {
        let attendeeId: String
        let kind: String
        let deliveredAt: Date
    }

    init(_ roster: StoredRoster) {
        version = Self.currentVersion
        eventId = roster.eventId
        owner = roster.owner
        scope = roster.scope
        since = roster.since
        syncedAt = roster.syncedAt
        ticketKeys = roster.ticketKeys.map {
            Key(keyId: $0.keyId, algorithm: $0.algorithm, publicKey: $0.publicKey, pem: $0.pem, current: $0.isCurrent)
        }
        registrations = roster.registrations.map { registration in
            Registration(
                id: registration.id,
                status: registration.status.rawValue,
                sessionId: registration.sessionId,
                contactName: registration.contactName,
                phoneLast4: registration.phoneLast4,
                paymentState: registration.paymentState.rawValue,
                amountDueCents: registration.amountDueCents,
                attendees: registration.attendees.map { Attendee(id: $0.id, name: $0.name, active: $0.isActive) },
                tickets: registration.tickets.map {
                    Ticket(id: $0.id, kind: $0.kind.rawValue, status: $0.status.rawValue, codeHash: $0.codeHash, attendeeId: $0.attendeeId)
                },
                checkins: registration.checkins.map {
                    Checkin(id: $0.id, attendeeId: $0.attendeeId, sessionId: $0.sessionId, dayId: $0.dayId, point: $0.point, scannedAt: $0.scannedAt, scannedBy: $0.scannedBy)
                },
                credentials: registration.credentials.map {
                    Credential(attendeeId: $0.attendeeId, kind: $0.kind.rawValue, deliveredAt: $0.deliveredAt)
                }
            )
        }
    }

    /// `nil` si no tiene dueño.
    func toDomain() -> StoredRoster? {
        guard !owner.isEmpty else { return nil }
        return StoredRoster(
            eventId: eventId,
            owner: owner,
            scope: scope,
            registrations: registrations.map { registration in
                RosterRegistration(
                    id: registration.id,
                    status: RegistrationStatus(apiValue: registration.status),
                    sessionId: registration.sessionId,
                    contactName: registration.contactName,
                    phoneLast4: registration.phoneLast4,
                    paymentState: StaffPaymentState(apiValue: registration.paymentState),
                    amountDueCents: registration.amountDueCents,
                    attendees: registration.attendees.map { RosterAttendee(id: $0.id, name: $0.name, isActive: $0.active) },
                    tickets: registration.tickets.map {
                        RosterTicket(
                            id: $0.id,
                            kind: TicketKind(apiValue: $0.kind),
                            status: TicketStatus(apiValue: $0.status),
                            codeHash: $0.codeHash,
                            attendeeId: $0.attendeeId
                        )
                    },
                    checkins: registration.checkins.map {
                        RosterCheckin(
                            id: $0.id,
                            attendeeId: $0.attendeeId,
                            sessionId: $0.sessionId,
                            dayId: $0.dayId,
                            point: $0.point,
                            scannedAt: $0.scannedAt,
                            scannedBy: $0.scannedBy
                        )
                    },
                    credentials: registration.credentials.map {
                        RosterCredential(attendeeId: $0.attendeeId, kind: CredentialKind(apiValue: $0.kind), deliveredAt: $0.deliveredAt)
                    }
                )
            },
            since: since,
            syncedAt: syncedAt,
            ticketKeys: ticketKeys.map {
                TicketKey(keyId: $0.keyId, algorithm: $0.algorithm, publicKey: $0.publicKey, pem: $0.pem, isCurrent: $0.current)
            }
        )
    }
}
