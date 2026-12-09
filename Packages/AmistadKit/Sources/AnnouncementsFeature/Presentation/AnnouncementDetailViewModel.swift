import AmistadCore
import Foundation
import Observation

/// Un aviso completo. Es a donde lleva la notificación: si llega solo el id, lo pide a la API.
@MainActor
@Observable
public final class AnnouncementDetailViewModel {
    public private(set) var state: ViewState<AnnouncementDetail>

    private let id: Announcement.ID
    private let repository: any AnnouncementsRepository
    private let session: any SessionStatus
    private let site: URL?

    /// - Parameters:
    ///   - announcement: el aviso, si ya se tiene (desde el buzón). Desde una notificación llega solo el id.
    ///   - site: el sitio público: una dirección del cuerpo que es de una pantalla de la app se abre en la app.
    public init(
        id: Announcement.ID,
        announcement: Announcement? = nil,
        repository: any AnnouncementsRepository,
        session: any SessionStatus,
        site: URL? = nil
    ) {
        self.id = id
        self.repository = repository
        self.session = session
        self.site = site
        state = announcement.map { .loaded(AnnouncementDetail($0)) } ?? .loading
    }

    /// «Ver el evento»: el aviso es de un evento. Se abre en la app.
    public var eventTarget: LinkTarget? {
        state.value?.eventId.map { .event(id: $0) }
    }

    /// A dónde lleva una dirección que se tocó en el cuerpo: una pantalla de la app (un evento, un aviso…) o el navegador.
    public func target(for url: URL) -> LinkTarget {
        guard let site, url.scheme?.lowercased() == "https" else { return .web(url) }
        return LinkTarget(url: url, site: site, isSignedIn: session.isSignedIn)
    }

    public func load() async {
        let generation = session.generation
        if state.value == nil {
            do {
                state = .loaded(AnnouncementDetail(try await repository.announcement(id: id)))
            } catch {
                // Cancelada: no es un error ni cuenta como hecha (al volver se pide de nuevo).
                if !isCancellation(error) { state.fail(with: error) }
                return
            }
        }
        // «Abierto» se cuenta una vez por cuenta y alimenta las estadísticas del panel.
        if state.value != nil, session.isSignedIn, session.generation == generation {
            try? await repository.markOpened(id: id)
        }
    }
}

/// Los textos de un aviso, listos para pintar.
public struct AnnouncementDetail: Equatable, Sendable {
    public let audience: String
    public let title: String
    /// «Sábado 12 de diciembre · 9:00 a.m.»
    public let sent: String
    public let body: String
    /// El cuerpo con sus direcciones separadas, para que se puedan tocar.
    public let bodyParts: [TextPart]
    /// El evento del aviso, si es de uno.
    public let eventId: String?
    /// La página del aviso en el sitio (`link`, la misma de la notificación): para compartirlo.
    public let shareURL: URL?

    init(_ announcement: Announcement) {
        audience = announcement.audience
        title = announcement.title.localized
        sent = "\(Fmt.longDay(announcement.sentAt)) · \(Fmt.time(announcement.sentAt))"
        body = announcement.body.localized
        bodyParts = textParts(body)
        eventId = announcement.eventId.flatMap { $0.isEmpty ? nil : $0 }
        shareURL = webURL(announcement.link).flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
    }
}
