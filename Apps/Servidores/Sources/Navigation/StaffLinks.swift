import AmistadCore
import Foundation

/// El único lugar que convierte una notificación o un enlace del sitio en lo que Servidores abre. Qué se abre lo
/// decide `StaffLinkTarget` (en `AmistadCore`, con sus pruebas); aquí solo se convierte en ruta.
enum StaffLinks {
    /// Lo que se abre.
    enum Destination: Equatable {
        /// «Hoy», sin evento.
        case home
        /// Una pantalla en la pila de «Hoy» (no en una hoja), como si se hubiera llegado desde ahí.
        case today(StaffRoute)
        /// Algo que Servidores no tiene: su página en el sitio, en el navegador.
        case web(URL)
    }

    /// A dónde lleva una notificación de Servidores. `nil` si no trae nada que abrir.
    static func destination(for push: PushDestination, site: URL) -> Destination? {
        StaffLinkTarget(push: push, site: site).map(destination)
    }

    /// Un enlace del sitio que llegó a la app (enlace universal): `nil` si no es de Servidores.
    static func appLink(for url: URL, site: URL) -> Destination? {
        guard url.scheme == "https" else { return nil }
        switch StaffLinkTarget(url: url, site: site) {
        case .web: return nil
        case let target: return destination(target)
        }
    }

    private static func destination(_ target: StaffLinkTarget) -> Destination {
        switch target {
        case .home: .home
        case .event(let id): .today(.event(id: id))
        case .web(let url): .web(url)
        }
    }
}
