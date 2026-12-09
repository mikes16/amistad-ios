import AmistadCore
import Foundation
import Observation

/// Un mensaje: el reproductor arriba (lo pone la app), título, fecha, descripción con enlaces, «Compartir» y, si se
/// abrió desde una serie, los episodios siguientes. Retoma donde iba («Seguir viendo») y guarda el avance mientras
/// se reproduce. En vivo no guarda nada.
@MainActor
@Observable
public final class MessageViewModel {
    public private(set) var state: ViewState<MessageDetail>
    /// Lo que se le pide al reproductor; `nil` mientras no se sabe desde dónde empezar.
    public private(set) var playback: PlaybackRequest?
    /// El reproductor no pudo con este video: se dice y se ofrece «Abrir en YouTube».
    public private(set) var playerFailed = false
    /// Terminó de reproducirse: se ofrece el siguiente episodio (no se reproduce solo).
    public private(set) var ended = false
    /// Los episodios que siguen en la serie desde la que se abrió.
    public private(set) var nextEpisodes: [MessageSummary] = []
    public let isLive: Bool

    private let messageId: MessageSummary.ID?
    private let videoId: String?
    private let liveTitle: String?
    /// La serie desde la que se abrió: los episodios siguientes se abren con ella, para seguir la cadena.
    public let seriesId: Series.ID?
    private let repository: (any MessagesRepository)?
    private let history: WatchHistory?
    /// La sesión con que se abrió: si cambia, ya no se guarda avance (el historial de la anterior se borró).
    private let generation: Int?
    private let now: @Sendable () -> Date
    private var resumedAt: Double?
    private var time: Double = 0
    private var duration: Double?
    private var lastSaved: Double?
    private var isPlaying = false
    /// El último estado que avisó el reproductor: uno repetido no vuelve a guardar.
    private var lastState: PlaybackEvent?
    private var keys = 0
    private var isVisible = true
    /// Ya llegó todo lo que se pide (el mensaje completo y, si se abrió desde una serie, la serie): al volver no se
    /// pide de nuevo. Una carga cancelada o sin red no cuenta.
    private var loaded = false
    /// Una carga va en camino: al volver mientras tanto no se pide otra.
    private var isLoading = false

    /// Un mensaje. Con `summary` (lo que traía la lista), el reproductor arranca sin esperar al mensaje completo.
    public init(
        messageId: MessageSummary.ID,
        summary: MessageSummary?,
        seriesId: Series.ID? = nil,
        repository: any MessagesRepository,
        history: WatchHistory,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.messageId = messageId
        videoId = summary?.youtubeVideoId
        liveTitle = nil
        self.seriesId = seriesId
        self.repository = repository
        self.history = history
        generation = history.generation
        self.now = now
        isLive = false
        state = summary.map { .loaded(MessageDetail(summary: $0, description: nil, views: nil)) } ?? .loading
        duration = summary?.durationSeconds.flatMap { $0 > 0 ? Double($0) : nil }
    }

    /// La reunión en vivo: el video de la transmisión, sin avance (aunque haya historial, no se escribe en él).
    public init(liveVideoId: String, title: String, history: WatchHistory? = nil) {
        messageId = nil
        videoId = liveVideoId
        liveTitle = title
        seriesId = nil
        repository = nil
        self.history = history
        generation = history?.generation
        now = { Date() }
        isLive = true
        state = .loading
        playback = PlaybackRequest(videoId: liveVideoId, startSeconds: 0, key: 0)
    }

    public var title: String {
        liveTitle ?? state.value?.summary.title ?? ""
    }

    /// «Domingo 12 de octubre de 2026 · 1,234 vistas».
    public var detail: String? {
        guard let message = state.value else { return nil }
        var parts: [String] = []
        if let published = message.summary.publishedAt {
            parts.append(Fmt.longDay(published))
        }
        if let views = message.views {
            parts.append(views == 1 ? "1 vista" : "\(Self.grouped(views)) vistas")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// La descripción, con sus enlaces tocables.
    public var description: [TextPart] {
        state.value?.description.map(TextPart.parts) ?? []
    }

    /// «Compartir»: la dirección del video en YouTube.
    public var shareURL: URL? {
        state.value.flatMap { webURL($0.summary.url) } ?? youtubeURL
    }

    /// «Abrir en YouTube», si el reproductor no pudo.
    public var youtubeURL: URL? {
        let id = state.value?.summary.youtubeVideoId ?? videoId
        return id.flatMap { URL(string: "https://www.youtube.com/watch?v=\($0)") }
    }

    /// Mientras se sabe desde dónde empezar: un indicador en el lugar del reproductor (no si el mensaje falló).
    public var showsPlayerPlaceholder: Bool {
        playback == nil && !playerFailed && state.error == nil && unavailable == nil
    }

    /// «Retomas en 12:34», con «Empezar de nuevo» a la mano.
    public var resumeNote: String? {
        guard let resumedAt, playback?.startSeconds == resumedAt else { return nil }
        return "Retomas en \(Self.clock(resumedAt))"
    }

    /// Al terminar, el episodio que sigue en la serie.
    public var nextEpisode: MessageSummary? {
        ended ? nextEpisodes.first : nil
    }

    /// Lo que se abre al tocar un episodio de la serie: con la serie, para que siga la cadena.
    public func destination(for episode: MessageSummary) -> MessagesDestination {
        .message(episode, seriesId: seriesId)
    }

    /// Al aparecer: arranca el reproductor con lo que ya se sabe, y pide el mensaje completo y la serie. Si ya
    /// llegaron, al volver a la pantalla no se piden de nuevo; si no llegaron (sin red, o la carga se canceló al
    /// cambiar de pestaña), sí.
    /// El mensaje ya no existe (se retiró o se ocultó) y no había nada de una lista que mostrar.
    public var unavailable: String? {
        isGone ? "Este mensaje ya no está disponible." : nil
    }

    /// La API contestó `not_found`: se retiró o se ocultó.
    private var isGone = false

    public func loadIfNeeded() async {
        guard !loaded, !isLoading else { return }
        await load()
    }

    /// Arranca el reproductor (desde donde iba) y pide el mensaje completo y la serie (si se abrió desde una).
    public func load() async {
        guard let messageId, let repository, let history else { return }
        isLoading = true
        defer { isLoading = false }
        if let videoId, playback == nil {
            await start(videoId: videoId, messageId: messageId, history: history)
        }
        if state.value == nil {
            state.startLoading()
        }
        var complete = true
        do {
            let message = try await repository.message(id: messageId)
            state = .loaded(message)
            if duration == nil, let seconds = message.summary.durationSeconds, seconds > 0 {
                duration = Double(seconds)
            }
        } catch {
            // Cancelada: no es un error (sigue cargando, o con lo de la lista) y al volver se pide de nuevo.
            if isCancellation(error) { return }
            if AppError(error).code == "not_found" {
                // Se retiró o se ocultó: ya no existe para la app. Sale de «Seguir viendo» y se dice que ya no está, no
                // un error: abierto desde un enlace (sin lo de una lista) o desde una lista vieja (lo que se veía se
                // queda, con el aviso, y su avance ya no se guarda).
                isGone = true
                await history.remove(messageId)
                if state.value == nil { state = .empty }
                loaded = true
                return
            }
            complete = false
            if state.value == nil {
                state.fail(with: error)
                return
            }
        }
        // Sin lo de la lista, arranca con el mensaje completo (`start` no rearma uno que ya está).
        if let videoId = state.value?.summary.youtubeVideoId {
            await start(videoId: videoId, messageId: messageId, history: history)
        }
        if let seriesId {
            do {
                let series = try await repository.series(id: seriesId)
                if let index = series.episodes.firstIndex(where: { $0.id == messageId }) {
                    nextEpisodes = Array(series.episodes[(index + 1)...])
                }
            } catch {
                complete = false
            }
        }
        loaded = complete
    }

    private func start(videoId: String, messageId: MessageSummary.ID, history: WatchHistory) async {
        let resumePoint = await history.resumePoint(for: messageId)
        // Ya hay reproductor (recargar, o llegó el mensaje completo): no se rearma ni cambia desde dónde retomó.
        guard playback == nil else { return }
        resumedAt = resumePoint
        playback = PlaybackRequest(videoId: videoId, startSeconds: resumePoint ?? 0, key: keys, paused: !isVisible)
    }

    /// «Empezar de nuevo»: el reproductor vuelve al principio.
    public func startOver() {
        guard let current = playback else { return }
        keys += 1
        resumedAt = nil
        ended = false
        lastSaved = nil
        time = 0
        playback = PlaybackRequest(videoId: current.videoId, startSeconds: 0, key: keys, paused: !isVisible)
    }

    /// «Reintentar» después de un error del reproductor: se vuelve a armar desde donde iba; si todavía no se
    /// reprodujo nada (el error llegó antes), desde donde arrancó (el punto de retomar).
    public func retryPlayer() {
        guard playerFailed, let current = playback else { return }
        playerFailed = false
        keys += 1
        playback = PlaybackRequest(videoId: current.videoId, startSeconds: time > 0 ? time : current.startSeconds, key: keys, paused: !isVisible)
    }

    /// La pantalla se ve o deja de verse (otra pantalla encima, otra pestaña). Al dejar de verse se pide la pausa
    /// (el reproductor de la app también pausa por su cuenta al desaparecer), deja de contar como reproduciendo y
    /// se guarda dónde iba. Lo que el reproductor avise al volver cuenta de nuevo, aunque repita el último estado
    /// (si la pausa no llegó, sigue reproduciendo y lo dice otra vez).
    public func visibilityChanged(_ visible: Bool) async {
        isVisible = visible
        if let current = playback, current.paused == visible {
            playback = PlaybackRequest(videoId: current.videoId, startSeconds: current.startSeconds, key: current.key, paused: !visible)
        }
        guard !visible else { return }
        isPlaying = false
        lastState = nil
        await save()
    }

    /// La app pasó a segundo plano: se guarda dónde iba, sin pedir la pausa. La app no declara audio en segundo
    /// plano, así que el sistema detiene la reproducción del teléfono por su cuenta; pedir la pausa solo apagaría
    /// la tele de quien manda el mensaje por AirPlay y bloquea el teléfono.
    ///
    /// Solo la pantalla que se ve: una que quedó atrás (en otra pestaña) ya guardó al dejar de verse, y guardarla
    /// otra vez la pasaría al frente de «Seguir viendo» sin que nada cambiara.
    public func movedToBackground() async {
        guard isVisible else { return }
        await save()
    }

    /// Lo que avisa el reproductor. Mientras se reproduce, el avance se guarda cada pocos segundos; al pausar o
    /// terminar, también. Un estado repetido no cuenta dos veces.
    public func handle(_ event: PlaybackEvent) async {
        switch event {
        case .time(let seconds):
            time = seconds
            // Si volvió atrás (otro punto del video), se cuenta desde ahí.
            if let last = lastSaved, seconds < last {
                lastSaved = seconds
            }
            if isPlaying, seconds - (lastSaved ?? 0) >= WatchHistory.saveInterval {
                await save()
            }
            return
        case .duration(let seconds):
            if seconds > 0 { duration = seconds }
            return
        default:
            break
        }
        guard event != lastState else { return }
        lastState = event
        switch event {
        case .playing:
            isPlaying = true
            ended = false
        case .paused:
            isPlaying = false
            await save()
        case .ended:
            isPlaying = false
            ended = true
            if let duration { time = duration }
            await save(ended: true)
        case .failed:
            isPlaying = false
            playerFailed = true
            lastState = nil
        case .time, .duration:
            break
        }
    }

    /// Se sale de la pantalla: se guarda dónde iba.
    public func disappear() async {
        await visibilityChanged(false)
    }

    private func save(ended: Bool = false) async {
        // En vivo no hay mensaje ni historial: no se guarda nada. Uno que ya no existe, tampoco.
        guard let messageId, let history, let generation, !isGone, time > 0 || ended else { return }
        lastSaved = time
        await history.record(messageId: messageId, seconds: time, duration: duration, ended: ended, generation: generation)
    }

    /// «12,345».
    static func grouped(_ number: Int) -> String {
        var digits = String(number)
        var groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        groups.insert(digits, at: 0)
        return groups.joined(separator: ",")
    }

    /// «1:02:03» o «12:34».
    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        let (hours, minutes, rest) = (total / 3600, (total % 3600) / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}
