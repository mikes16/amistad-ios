import AmistadCore
import Foundation

/// Lo que la API dice de toda la app (mantenimiento y la regla de versión), con una operación propia y pequeña.
public protocol ServiceStatusRepository: Sendable {
    func serviceStatus() async throws -> ServiceStatus
}

/// Cuándo se tocó «Ahora no» en el aviso de una versión recomendada, por versión.
public protocol UpdateReminders: Sendable {
    func dismissedAt(version: String) -> Date?
    func dismiss(version: String, at date: Date)
}
