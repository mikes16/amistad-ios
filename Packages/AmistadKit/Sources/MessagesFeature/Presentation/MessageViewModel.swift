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
    private let seriesId: Series.ID?
    private let repository: (any MessagesRepository)?
    private let history: WatchHistory?
    private let now: @Sendable () -> Date
    private var resumedAt: Double?
    private var time: Double = 0
    private var duration: Double?
    private var lastSaved: Double?
    private var isPlaying = false
    private var keys = 0

    /// Un mensaje. Con `summary`, se pinta mientras llega el completo.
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
        self.now = now
        isLive = false
        state = summary.map { .loaded(MessageDetail(summary: $0, description: nil, views: nil)) } ?? .loading
        duration = summary?.durationSeconds.map(Double.init)
    }

    /// La reunión en vivo: el video de la transmisión, sin avance.
    public init(liveVideoId: String, title: String) {
        messageId = nil
        videoId = liveVideoId
        liveTitle = title
        seriesId = nil
        repository = nil
        history = nil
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

    /// «Retomas en 12:34», con «Empezar de nuevo» a la mano.
    public var resumeNote: String? {
        guard let resumedAt, playback?.startSeconds == resumedAt else { return nil }
        return "Retomas en \(Self.clock(resumedAt))"
    }

    /// Al terminar, el episodio que sigue en la serie.
    public var nextEpisode: MessageSummary? {
        ended ? nextEpisodes.first : nil
    }

    /// Pide el mensaje completo, la serie (si se abrió desde una) y desde dónde retomar.
    public func load() async {
        guard let messageId, let repository, let history else { return }
        if state.value == nil {
            state.startLoading()
        }
        do {
            let message = try await repository.message(id: messageId)
            state = .loaded(message)
            duration = duration ?? message.summary.durationSeconds.map(Double.init)
        } catch {
            if state.value == nil {
                state.fail(with: error)
                return
            }
        }
        if playback == nil, let videoId = state.value?.summary.youtubeVideoId {
            resumedAt = await history.resumePoint(for: messageId)
            playback = PlaybackRequest(videoId: videoId, startSeconds: resumedAt ?? 0, key: keys)
        }
        if let seriesId, let series = try? await repository.series(id: seriesId),
           let index = series.episodes.firstIndex(where: { $0.id == messageId }) {
            nextEpisodes = Array(series.episodes[(index + 1)...])
        }
    }

    /// «Empezar de nuevo»: el reproductor vuelve al principio.
    public func startOver() {
        guard let current = playback else { return }
        keys += 1
        resumedAt = nil
        ended = false
        playback = PlaybackRequest(videoId: current.videoId, startSeconds: 0, key: keys)
    }

    /// Lo que avisa el reproductor. Mientras se reproduce, el avance se guarda cada pocos segundos; al pausar o
    /// terminar, también.
    public func handle(_ event: PlaybackEvent) async {
        switch event {
        case .time(let seconds):
            time = seconds
            if isPlaying, seconds - (lastSaved ?? 0) >= WatchHistory.saveInterval {
                await save()
            }
        case .duration(let seconds):
            if seconds > 0 { duration = seconds }
        case .playing:
            isPlaying = true
            ended = false
            playerFailed = false
        case .paused:
            isPlaying = false
            await save()
        case .ended:
            isPlaying = false
            ended = true
            if let duration { time = duration }
            await save()
        case .failed:
            isPlaying = false
            playerFailed = true
        }
    }

    /// Se sale de la pantalla: se guarda dónde iba.
    public func disappear() async {
        isPlaying = false
        await save()
    }

    private func save() async {
        // En vivo no hay mensaje ni historial: no se guarda nada.
        guard let messageId, let history, time > 0 else { return }
        lastSaved = time
        await history.record(messageId: messageId, seconds: time, duration: duration)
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
