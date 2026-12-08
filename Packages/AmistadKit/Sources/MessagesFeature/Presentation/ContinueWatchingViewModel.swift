import AmistadCore
import Foundation
import Observation

/// «Seguir viendo» (en Inicio y en la pestaña Mensajes): lo empezado en este teléfono y no terminado, con su barra
/// de avance. Los datos de cada video salen de la API (de uno en uno: no hay `messages(ids:)`); uno que ya no
/// existe se quita sin decir nada. Solo se vuelven a pedir cuando cambia lo guardado, no en cada aparición.
@MainActor
@Observable
public final class ContinueWatchingViewModel {
    /// Lo que se muestra, del más reciente al más viejo.
    public private(set) var rows: [ContinueRow] = []

    static let shown = 10

    private let repository: any MessagesRepository
    private let history: WatchHistory
    private var loads = 0
    /// La versión del historial que ya se mostró.
    private var shownVersion: Int?

    public init(repository: any MessagesRepository, history: WatchHistory) {
        self.repository = repository
        self.history = history
    }

    /// Cambia cuando cambia el historial: la vista vuelve a cargar.
    public var reloadKey: Int { history.version }

    /// Carga si cambió lo guardado desde la última vez (o nunca cargó).
    public func loadIfChanged() async {
        guard shownVersion != history.version else { return }
        await load()
    }

    public func load() async {
        shownVersion = history.version
        loads += 1
        let load = loads
        let entries = Array(await history.continueWatching().prefix(Self.shown))
        var found: [String: MessageSummary] = [:]
        await withTaskGroup(of: (String, MessageSummary?, Bool).self) { group in
            for entry in entries {
                let repository = repository
                group.addTask {
                    do {
                        return (entry.messageId, try await repository.message(id: entry.messageId).summary, false)
                    } catch {
                        return (entry.messageId, nil, AppError(error).code == "not_found")
                    }
                }
            }
            for await (id, message, gone) in group {
                if let message {
                    found[id] = message
                } else if gone {
                    await history.remove(id)
                }
            }
        }
        guard load == loads else { return }
        rows = entries.compactMap { entry in found[entry.messageId].map { ContinueRow(message: $0, progress: entry) } }
    }

    /// «Borrar lo que vi».
    public func clear() async {
        await history.clear()
        rows = []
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
