import Combine
import Foundation
import MessagesFeature
import SwiftUI
import YouTubePlayerKit

/// El reproductor de YouTube en el hueco de `MessageScreen`. Es el único archivo que importa YouTubePlayerKit (el
/// script de reglas lo revisa), y no decide nada: arma el reproductor con lo que pide `PlaybackRequest` y pasa
/// cada aviso a `events`; qué significa lo decide `MessageViewModel`.
///
/// Privacidad y reglas de YouTube: el iframe oficial, sin reproducción en segundo plano, sin imagen en imagen, sin
/// descargar nada, y con datos del sitio que no se guardan entre sesiones (`useNonPersistentWebsiteDataStore`). La
/// librería no ofrece el dominio de privacidad mejorada (`youtube-nocookie.com`) en esta versión.
struct YouTubePlayerSlot: View {
    let events: (PlaybackEvent) -> Void
    @StateObject private var player: YouTubePlayer

    init(request: PlaybackRequest, events: @escaping (PlaybackEvent) -> Void) {
        self.events = events
        _player = StateObject(wrappedValue: YouTubePlayer(
            source: .video(id: request.videoId),
            parameters: .init(
                autoPlay: false,
                startTime: request.startSeconds > 0 ? Measurement(value: request.startSeconds, unit: UnitDuration.seconds) : nil,
                showFullscreenButton: true,
                restrictRelatedVideosToSameChannel: true
            ),
            configuration: .init(
                fullscreenMode: .system,
                allowsPictureInPictureMediaPlayback: false,
                useNonPersistentWebsiteDataStore: true
            )
        ))
    }

    var body: some View {
        YouTubePlayerView(player)
            .onReceive(player.currentTimePublisher.receive(on: DispatchQueue.main)) { time in
                events(.time(time.converted(to: .seconds).value))
            }
            .onReceive(player.durationPublisher.receive(on: DispatchQueue.main)) { duration in
                events(.duration(duration.converted(to: .seconds).value))
            }
            .onReceive(player.playbackStatePublisher) { state in
                switch state {
                case .playing: events(.playing)
                case .paused: events(.paused)
                case .ended: events(.ended)
                default: break
                }
            }
            .onReceive(player.statePublisher) { state in
                if case .error = state {
                    events(.failed)
                }
            }
    }
}
