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
    let request: PlaybackRequest
    let events: (PlaybackEvent) -> Void
    @StateObject private var player: YouTubePlayer

    init(request: PlaybackRequest, events: @escaping (PlaybackEvent) -> Void) {
        self.request = request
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
            // Una suscripción por aparición (no en cada evaluación de `body`), en el hilo principal.
            .task {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { @MainActor in
                        for await time in player.currentTimePublisher.receive(on: DispatchQueue.main).values {
                            events(.time(time.converted(to: .seconds).value))
                        }
                    }
                    group.addTask { @MainActor in
                        for await duration in player.durationPublisher.receive(on: DispatchQueue.main).values {
                            events(.duration(duration.converted(to: .seconds).value))
                        }
                    }
                    group.addTask { @MainActor in
                        for await state in player.playbackStatePublisher.values {
                            switch state {
                            case .playing: events(.playing)
                            case .paused: events(.paused)
                            case .ended: events(.ended)
                            default: break
                            }
                        }
                    }
                    group.addTask { @MainActor in
                        for await state in player.statePublisher.values {
                            if case .error = state {
                                events(.failed)
                            }
                        }
                    }
                }
            }
            // El view model pide la pausa (la pantalla dejó de verse).
            .onChange(of: request.paused) { _, paused in
                if paused {
                    Task { try? await player.pause() }
                }
            }
            // Y al desaparecer pausa aquí mismo, sin depender de que el pedido llegue a una vista que ya no se ve.
            .onDisappear {
                Task { try? await player.pause() }
            }
    }
}
