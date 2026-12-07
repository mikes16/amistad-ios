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

    /// - Parameter announcement: el aviso, si ya se tiene (desde el buzón). Desde una notificación llega solo el id.
    public init(
        id: Announcement.ID,
        announcement: Announcement? = nil,
        repository: any AnnouncementsRepository,
        session: any SessionStatus
    ) {
        self.id = id
        self.repository = repository
        self.session = session
        state = announcement.map { .loaded(AnnouncementDetail($0)) } ?? .loading
    }

    public func load() async {
        let generation = session.generation
        if state.value == nil {
            do {
                state = .loaded(AnnouncementDetail(try await repository.announcement(id: id)))
            } catch {
                state.fail(with: error)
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

    init(_ announcement: Announcement) {
        audience = announcement.audience
        title = announcement.title.localized
        sent = "\(Fmt.longDay(announcement.sentAt)) · \(Fmt.time(announcement.sentAt))"
        body = announcement.body.localized
    }
}
