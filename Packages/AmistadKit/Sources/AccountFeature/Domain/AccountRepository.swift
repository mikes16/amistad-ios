import AmistadCore
import Foundation

/// Mi cuenta en la API. Pide sesión.
public protocol AccountRepository: Sendable {
    func me() async throws -> Me
}
