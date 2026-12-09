import AmistadCore
import Foundation

/// Mis permisos de Servidores guardados en un archivo del teléfono (`profile.json`), para entrar sin red.
///
/// Como la lista (`FileRosterStore`): se escribe con `ProtectedFiles` (de una vez, protegido hasta el primer
/// desbloqueo y fuera de los respaldos), lleva la llave de la cuenta dueña y las fechas en milisegundos enteros; uno
/// de otra versión, sin dueño o que no se entiende no se entrega y se quita; un borrado que no se puede queda marcado
/// (`RemovalMarks`) y no se vuelve a entregar. Qué se guarda y a quién se entrega lo decide `OfflineProfile`.
///
/// Como `FileRosterStore`, lee y escribe en su propia cola (`FileQueue`), no en el grupo cooperativo.
final class FileProfileStore: StaffProfileStore, @unchecked Sendable {
    private let files: ProtectedFiles
    private let file: URL
    private let queue = FileQueue(label: "org.somosamistad.staff.profile")
    private lazy var marks = RemovalMarks(files: files)

    init(files: ProtectedFiles) {
        self.files = files
        file = files.url("profile.json")
    }

    func load() async -> StoredStaffProfile? {
        await queue.run { self.loadNow() }
    }

    func save(_ profile: StoredStaffProfile) async -> Bool {
        await queue.run { self.saveNow(profile) }
    }

    func remove() async -> Bool {
        await queue.run { self.remove(self.file) }
    }

    // MARK: - En la cola

    private func loadNow() -> StoredStaffProfile? {
        if marks.contains(file.lastPathComponent) {
            _ = remove(file)
            return nil
        }
        guard let data = files.read(file) else { return nil }
        if let stored = try? JSONDecoder().decode(StoredProfileDTO.self, from: data),
           stored.version == StoredProfileDTO.currentVersion,
           let profile = stored.toDomain() {
            return profile
        }
        _ = remove(file)
        return nil
    }

    private func saveNow(_ profile: StoredStaffProfile) -> Bool {
        do {
            try files.write(JSONEncoder().encode(StoredProfileDTO(profile)), to: file)
            marks.unmark(file.lastPathComponent)
            return true
        } catch {
            return false
        }
    }

    private func remove(_ file: URL) -> Bool {
        if files.remove(file, leaving: Data("{}".utf8)) {
            marks.unmark(file.lastPathComponent)
            return true
        }
        marks.mark(file.lastPathComponent)
        return false
    }
}

/// Lo que se escribe en `profile.json`.
struct StoredProfileDTO: Codable, Sendable {
    static let currentVersion = 1

    let version: Int
    let owner: String
    let savedAt: Int64
    /// La hora más tarde que se vio usando estos permisos; sin ella, `savedAt`.
    let seenAt: Int64?
    let personId: String
    let name: String
    let events: [Event]
    let requests: [SavedRequest]
    let keys: [Key]

    struct Event: Codable, Sendable {
        let id: String
        let title: String
        let titleEn: String?
        let startsOn: String
        let endsOn: String
        let grants: [Grant]
        /// Si la iglesia canceló el evento (9c). Falta en los archivos de antes: no cancelado.
        let cancelled: Bool?
    }

    struct Grant: Codable, Sendable {
        let id: String
        let permission: String
        let dayId: String?
        let sessionId: String?
        let expiresAt: Int64?
        let grantedBy: String
    }

    struct SavedRequest: Codable, Sendable {
        let id: String
        let eventId: String?
        let eventTitle: String?
        let eventTitleEn: String?
        let permission: String?
        let status: String
        let createdAt: Int64
        let decidedAt: Int64?
    }

    struct Key: Codable, Sendable {
        let keyId: String
        let algorithm: String
        let publicKey: String
        let pem: String
        let current: Bool
    }

    init(_ stored: StoredStaffProfile) {
        let profile = stored.profile
        version = Self.currentVersion
        owner = stored.owner
        savedAt = stored.savedAt.millisecondsSince1970
        seenAt = stored.seenAt.millisecondsSince1970
        personId = profile.personId
        name = profile.name
        events = profile.events.map { event in
            Event(
                id: event.id,
                title: event.title.es,
                titleEn: event.title.en,
                startsOn: event.startsOn.iso,
                endsOn: event.endsOn.iso,
                grants: event.grants.map {
                    // Tal como lo dio el servidor: «en vigor hasta la siguiente respuesta» no se guarda.
                    Grant(
                        id: $0.id, permission: $0.permission.rawValue, dayId: $0.dayId, sessionId: $0.sessionId,
                        expiresAt: $0.expiresAt?.millisecondsSince1970, grantedBy: $0.grantedBy
                    )
                },
                cancelled: event.cancelled
            )
        }
        requests = profile.accessRequests.map {
            SavedRequest(
                id: $0.id, eventId: $0.eventId, eventTitle: $0.eventTitle?.es, eventTitleEn: $0.eventTitle?.en,
                permission: $0.permission?.rawValue, status: $0.status.rawValue,
                createdAt: $0.createdAt.millisecondsSince1970, decidedAt: $0.decidedAt?.millisecondsSince1970
            )
        }
        keys = profile.ticketKeys.map {
            Key(keyId: $0.keyId, algorithm: $0.algorithm, publicKey: $0.publicKey, pem: $0.pem, current: $0.isCurrent)
        }
    }

    /// `nil` si no tiene dueño o una fecha no se entiende.
    func toDomain() -> StoredStaffProfile? {
        guard !owner.isEmpty else { return nil }
        var parsed: [StaffEvent] = []
        for event in events {
            guard let startsOn = CalendarDay(iso: event.startsOn), let endsOn = CalendarDay(iso: event.endsOn) else { return nil }
            parsed.append(StaffEvent(
                id: event.id,
                title: LocalizedText(es: event.title, en: event.titleEn),
                startsOn: startsOn,
                endsOn: endsOn,
                grants: event.grants.map {
                    StaffGrant(
                        id: $0.id, permission: StaffPermission(apiValue: $0.permission), dayId: $0.dayId,
                        sessionId: $0.sessionId, expiresAt: $0.expiresAt.map(Date.init(milliseconds:)), grantedBy: $0.grantedBy
                    )
                },
                cancelled: event.cancelled ?? false
            ))
        }
        let profile = StaffProfile(
            personId: personId,
            name: name,
            events: parsed,
            accessRequests: requests.map { request in
                StaffAccessRequest(
                    id: request.id,
                    eventId: request.eventId,
                    eventTitle: request.eventTitle.map { LocalizedText(es: $0, en: request.eventTitleEn) },
                    permission: request.permission.map(StaffPermission.init(apiValue:)),
                    status: StaffAccessRequest.Status(apiValue: request.status),
                    createdAt: Date(milliseconds: request.createdAt),
                    decidedAt: request.decidedAt.map(Date.init(milliseconds:))
                )
            },
            ticketKeys: keys.map {
                TicketKey(keyId: $0.keyId, algorithm: $0.algorithm, publicKey: $0.publicKey, pem: $0.pem, isCurrent: $0.current)
            }
        )
        return StoredStaffProfile(
            owner: owner, profile: profile, savedAt: Date(milliseconds: savedAt), seenAt: seenAt.map(Date.init(milliseconds:))
        )
    }
}
