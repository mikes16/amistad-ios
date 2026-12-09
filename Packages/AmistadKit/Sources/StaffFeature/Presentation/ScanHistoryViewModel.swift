import AmistadCore
import Foundation
import Observation

/// El historial del turno: lo que marcó este teléfono en el evento, lo más nuevo arriba, con su estado (pendiente,
/// subido, corregido por el servidor, retenido) y cuántas faltan por registrar. Lo que la API contestó distinto de lo
/// que decidió la puerta se dice aquí: «ya había entrado a las 5:42 p.m., con Laura», el aviso de otro teléfono o del
/// reloj mal puesto, y por qué quedó retenida una entrada. «Subir ahora» también vuelve a mandar lo retenido; lo
/// retenido solo se quita sin subir con «Descartar», confirmado. Lo de una versión anterior que no se pudo leer también
/// se puede descartar así.
@MainActor
@Observable
public final class ScanHistoryViewModel {
    public struct Row: Identifiable, Equatable, Sendable {
        public enum State: Equatable, Sendable {
            /// Falta subirla.
            case pending
            /// La API la registró como se marcó.
            case uploaded
            /// La API la registró, con un aviso (otro teléfono, el reloj).
            case warning
            /// La API dijo otra cosa: no se registró (o no toda).
            case corrected
            /// La API no la aceptó: no se registró y queda retenida (se vuelve a mandar o se descarta a mano).
            case held
        }

        public let id: String
        /// A nombre de quién.
        public let title: String
        /// «3 personas · 6:05 p.m. · Puerta 1 · sin señal».
        public let subtitle: String
        public let state: State
        /// «Pendiente de subir», «Subida», «Ana: ya había entrado a las 5:42 p.m. (escaneó Laura Méndez)».
        public let detail: String
    }

    public let eventId: String
    public private(set) var rows: [Row] = []
    public private(set) var isUploading = false
    public private(set) var uploadProblem: String?
    private var loadedGeneration: Int?
    private let scans: ScanQueue
    private let session: any SessionStatus
    private let isOnline: @MainActor () -> Bool

    public init(eventId: String, scans: ScanQueue, session: any SessionStatus, isOnline: @escaping @MainActor () -> Bool) {
        self.eventId = eventId
        self.scans = scans
        self.session = session
        self.isOnline = isOnline
    }

    /// Cambia con la sesión, con cada entrada y con cada respuesta: se vuelve a leer.
    public var reloadKey: String { "\(session.generation)#\(scans.version)" }

    /// Cuántas no ha registrado la API (pendientes o retenidas).
    public var pendingCount: Int {
        _ = scans.version
        return scans.pendingCount(eventId: eventId)
    }

    /// Cuántas retenidas hay.
    public var heldCount: Int {
        _ = scans.version
        return scans.heldCount(eventId: eventId)
    }

    /// Hay entradas en un archivo que esta versión no pudo leer.
    public var setAsideNotice: String? {
        _ = scans.version
        return scans.hasSetAside ? ScanText.setAside : nil
    }

    /// Lo que pregunta «Descartar»: cuántas y por qué no se registraron.
    public var discardQuestion: String? {
        let held = visibleRows.filter { $0.state == .held }
        guard !held.isEmpty else { return nil }
        let reasons = Sentences.join(Array(Set(held.map(\.detail))).sorted())
        let what = held.count == 1 ? "1 entrada retenida" : "\(held.count) entradas retenidas"
        return "Se borran de este teléfono \(what) que la API no registró (\(reasons)) y ya no se suben."
    }

    /// «Descartar», ya confirmado: quita lo retenido sin subirlo.
    public func discardHeld() async {
        _ = await scans.discardHeld(eventId: eventId)
        await load()
    }

    /// Cuántas entradas parece traer lo que no se pudo leer de esta cuenta (se puede descartar a mano).
    public var setAsideCount: Int {
        _ = scans.version
        return scans.setAsideCount
    }

    /// Lo que pregunta «Descartar» lo que no se pudo leer.
    public var discardSetAsideQuestion: String? {
        let count = setAsideCount
        guard count > 0 else { return nil }
        let what = count == 1 ? "al menos 1 entrada" : "unas \(count) entradas"
        return "Se borran de este teléfono \(what) de una versión anterior que no se pudieron leer: la API no las registró y ya no se suben."
    }

    /// «Descartar» lo que no se pudo leer, ya confirmado.
    public func discardSetAside() async {
        _ = await scans.discardSetAside()
        await load()
    }

    /// Lo que se muestra, si es de esta sesión.
    public var visibleRows: [Row] { loadedGeneration == session.generation ? rows : [] }

    public func load() async {
        let generation = session.generation
        let all = await scans.scans(eventId: eventId)
        guard session.generation == generation else { return }
        rows = all.reversed().map(Self.row)
        loadedGeneration = generation
    }

    /// «Subir ahora»: también lo retenido.
    public func upload() async {
        guard !isUploading else { return }
        isUploading = true
        uploadProblem = nil
        defer { isUploading = false }
        let status = await scans.upload(eventId: eventId, retryingHeld: true)
        switch status {
        case .done, .nothing:
            break
        case .offline:
            uploadProblem = isOnline() ? "La API no contestó. Se vuelve a intentar solo." : "Sin señal. Se suben solas cuando vuelva."
        case .failed(let error):
            uploadProblem = StaffText.failure(error, doing: "subir las entradas") + " Se vuelve a intentar solo."
        case .sessionEnded:
            uploadProblem = "Tu sesión terminó. Se suben cuando vuelvas a entrar con esta cuenta."
        }
        await load()
    }

    // MARK: - Filas

    static func row(_ scan: DoorScan) -> Row {
        var parts: [String] = []
        if scan.people.count > 1 { parts.append(StaffText.people(scan.people.count)) }
        parts.append(Fmt.time(scan.scannedAt))
        if let point = scan.point, !point.isEmpty { parts.append(point) }
        if scan.byHand { parts.append("a mano") }
        if scan.offline { parts.append("sin señal") }
        let title = scan.contactName.isEmpty ? scan.people.map(\.name).joined(separator: ", ") : scan.contactName
        let (state, detail) = status(of: scan)
        return Row(id: scan.id, title: title, subtitle: parts.joined(separator: " · "), state: state, detail: detail)
    }

    static func status(of scan: DoorScan) -> (Row.State, String) {
        switch scan.answer {
        case nil:
            return (.pending, "Pendiente de subir")
        case .held(_, let message):
            return (.held, message)
        case .answered(let outcomes):
            var state = Row.State.uploaded
            var lines: [String] = []
            let named = scan.people.count > 1
            for outcome in outcomes {
                let name = scan.people.first { $0.id == outcome.attendeeId }?.name
                let prefix = named ? (name.map { "\($0): " } ?? "") : ""
                switch outcome.result {
                case .accepted:
                    if outcome.replacedLaterScan {
                        state = state == .corrected ? state : .warning
                        lines.append(prefix + "este boleto también se escaneó en otro teléfono, más tarde; vale esta entrada.")
                    }
                case .duplicate where (outcome.firstScannedAt ?? .distantPast) > scan.scannedAt:
                    // Esta entrada es más temprana, pero mi Entrada se dio después de su hora: se queda la que ya estaba.
                    state = .corrected
                    lines.append(prefix + "ya tenía otra entrada registrada" + first(outcome) + "; se queda esa.")
                case .duplicate:
                    state = .corrected
                    lines.append(prefix + "ya había entrado" + first(outcome) + ".")
                case .reentry:
                    state = .corrected
                    lines.append(prefix + "ya había entrado" + first(outcome) + "; no se registró otra entrada.")
                default:
                    state = .corrected
                    lines.append(prefix + "no se registró: " + outcome.message)
                }
            }
            if outcomes.contains(where: \.scannedAtAdjusted) {
                if state == .uploaded { state = .warning }
                lines.append("El reloj del teléfono estaba mal puesto: se usó la hora del servidor.")
            }
            guard !lines.isEmpty else { return (.uploaded, "Subida") }
            return (state, Sentences.join(lines.map(\.capitalizedFirst)))
        }
    }

    /// « a las 5:42 p.m., con Laura Méndez».
    private static func first(_ outcome: CheckinOutcome) -> String {
        var text = ""
        if let at = outcome.firstScannedAt { text += " a las \(Fmt.time(at))" }
        if let by = outcome.firstScannedBy, !by.isEmpty { text += ", con \(by)" }
        return text
    }
}
