import AmistadCore
import Foundation
import Observation

/// «Seguir viendo» (en Inicio y en la pestaña Mensajes): lo empezado en este teléfono y no terminado, con su barra
/// de avance. Los datos de cada video salen de la API (de uno en uno: no hay `messages(ids:)`); uno que ya no
/// existe se quita sin decir nada. Solo se vuelven a pedir cuando cambia lo guardado, no en cada aparición.
///
/// Una carga cuenta como hecha solo si llegó todo: si se cancela (otra pestaña, la lista se deslizó) no cambia lo
/// que se ve, y si a alguno le faltó la red se queda lo que ya se sabía de él. En los dos casos se vuelve a pedir
/// la siguiente vez que aparece.
@MainActor
@Observable
public final class ContinueWatchingViewModel {
    /// Lo que se muestra, del más reciente al más viejo.
    public private(set) var rows: [ContinueRow] = []

    static let shown = 10

    private let repository: any MessagesRepository
    private let history: WatchHistory
    private var loads = 0
    /// La versión del historial que ya se mostró completa.
    private var shownVersion: Int?

    public init(repository: any MessagesRepository, history: WatchHistory) {
        self.repository = repository
        self.history = history
    }

    /// Cambia cuando cambia el historial: la vista vuelve a cargar.
    public var reloadKey: Int { history.version }

    /// Carga si cambió lo guardado desde la última carga completa (o nunca llegó una).
    public func loadIfChanged() async {
        guard shownVersion != history.version else { return }
        await load()
    }

    public func load() async {
        loads += 1
        let load = loads
        let version = history.version
        let entries = Array(await history.continueWatching().prefix(Self.shown))
        var found: [String: MessageSummary] = [:]
        var failed: Set<String> = []
        await withTaskGroup(of: (String, Answer).self) { group in
            for entry in entries {
                let repository = repository
                group.addTask {
                    do {
                        return (entry.messageId, .found(try await repository.message(id: entry.messageId).summary))
                    } catch {
                        return (entry.messageId, AppError(error).code == "not_found" ? .gone : .failed)
                    }
                }
            }
            for await (id, answer) in group {
                switch answer {
                case .found(let message):
                    found[id] = message
                case .gone:
                    await history.remove(id)
                case .failed:
                    failed.insert(id)
                }
            }
        }
        // Cancelada (otra pestaña, la lista se deslizó): lo que se ve se queda, y al aparecer se pide de nuevo.
        guard !Task.isCancelled, load == loads else { return }
        // A lo que le faltó la red se le deja lo que ya se sabía (lo que ya se veía).
        let known = Dictionary(rows.map { ($0.id, $0.message) }, uniquingKeysWith: { first, _ in first })
        rows = entries.compactMap { entry in
            let message = found[entry.messageId] ?? (failed.contains(entry.messageId) ? known[entry.messageId] : nil)
            return message.map { ContinueRow(message: $0, progress: entry) }
        }
        // Se anota la versión de cuando empezó: lo que cambió mientras tanto se vuelve a pedir. Quitar uno que ya no
        // existe también cambia el historial: una carga más, y ahí termina (ya no está).
        if failed.isEmpty {
            shownVersion = version
        }
    }

    /// «Borrar lo que vi». Una carga en camino ya no se muestra.
    public func clear() async {
        loads += 1
        await history.clear()
        rows = []
    }

    /// Lo que contestó la API por un video.
    private enum Answer: Sendable {
        case found(MessageSummary)
        /// Ya no existe (`not_found`).
        case gone
        /// Faltó la red (u otro error): se vuelve a pedir.
        case failed
    }
}

/// Un video a medias.
public struct ContinueRow: Identifiable, Equatable, Sendable {
    public let message: MessageSummary
    public let title: String
    public let thumbnailURL: URL?
    /// De 0 a 1.
    public let fraction: Double
    /// «Quedan 12 min».
    public let remaining: String?

    public var id: String { message.id }

    init(message: MessageSummary, progress: WatchProgress) {
        self.message = message
        title = message.title
        thumbnailURL = webURL(message.thumbnailUrl)
        let duration = (progress.duration ?? message.durationSeconds.map(Double.init)).flatMap { $0 > 0 ? $0 : nil }
        fraction = duration.map { min(1, max(0, progress.seconds / $0)) } ?? 0
        remaining = duration.map { "Quedan \(Fmt.duration(seconds: max(60, Int($0 - progress.seconds))))" }
    }
}
