import AmistadCore
import Foundation

/// Lo que se tocó en Inicio. Inicio no sabe a dónde lleva: avisa y la app decide.
public enum HomeDestination: Hashable, Sendable {
    /// El aviso destacado: el buzón de avisos.
    case announcements
    /// «Mis eventos».
    case myEvents
    /// Los boletos de mi próximo evento.
    case tickets(MyRegistration)
    /// Mi próximo evento, si está apartado: mi registro, con lo que falta pagar.
    case registration(MyRegistration)
    /// Un evento de «Próximos eventos».
    case event(EventCard)
    /// «Ver todos» de Mensajes.
    case allMessages
    /// «Ver todos» de Próximos eventos.
    case allEvents
    /// «Ver todos» de Grupos, o un tipo de grupo.
    case allGroups
    /// El botón de mi cuenta, arriba a la derecha.
    case account
}
