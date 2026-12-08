import AmistadCore
import Foundation

/// Lo que se tocó en Inicio. Inicio no sabe a dónde lleva: avisa y la app decide.
public enum HomeDestination: Hashable, Sendable {
    /// El aviso destacado: el buzón de avisos.
    case announcements
    /// «Mis eventos».
    case myEvents
    /// «Mis boletos»: los guardados en el teléfono, cuando Inicio no pudo cargar.
    case myTickets
    /// Los boletos de mi próximo evento.
    case tickets(MyRegistration)
    /// Mi próximo evento, si está apartado: mi registro, con lo que falta pagar.
    case registration(MyRegistration)
    /// Un evento de «Próximos eventos».
    case event(EventCard)
    /// «Ver todos» de Mensajes.
    case allMessages
    /// Un mensaje del estante: se ve en la app.
    case message(MessageSummary)
    /// La serie actual.
    case series(id: String)
    /// La reunión en vivo, en el reproductor de la app.
    case live(videoId: String, title: String)
    /// «Ver todos» de Próximos eventos.
    case allEvents
    /// «Ver todos» de Grupos, o un tipo de grupo.
    case allGroups
    /// El botón de mi cuenta, arriba a la derecha.
    case account
    /// Un atajo de «Conoce Amistad»: una pantalla de la app o una página, en el navegador.
    case link(LinkTarget)
}
