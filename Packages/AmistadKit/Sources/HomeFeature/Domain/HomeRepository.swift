import AmistadCore
import Foundation

/// Lo que Inicio necesita de la API.
public protocol HomeRepository: Sendable {
    /// Lo que Inicio muestra a cualquiera, con o sin sesión. Una sola llamada. `day` es hoy en la iglesia.
    func feed(from day: CalendarDay) async throws -> HomeFeed
    /// Lo que Inicio agrega con sesión: el saludo y mis registros próximos.
    func mine() async throws -> HomeMine
}
