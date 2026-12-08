import AmistadAPI
import AmistadCore
import Foundation

/// Mantenimiento y la regla de versión contra la API de GraphQL (`config`, solo esas dos partes).
struct GraphQLServiceStatusRepository: ServiceStatusRepository {
    let api: GraphQLClient

    func serviceStatus() async throws -> ServiceStatus {
        try await api.perform(Operations.serviceStatus).config.toDomain()
    }
}

/// Respuesta de `ServiceStatus`.
struct ServiceStatusResponse: Decodable, Sendable {
    let config: ServiceStatusDTO
}

struct ServiceStatusDTO: Decodable, Sendable {
    let maintenance: MaintenanceDTO
    let update: UpdateDTO?

    struct MaintenanceDTO: Decodable, Sendable {
        let active: Bool
        let message: LocalizedTextDTO?
    }

    struct UpdateDTO: Decodable, Sendable {
        let required: Bool
        let recommended: Bool
        let minVersion: String
        let recommendedVersion: String
        let latestVersion: String
        let remindAfterDays: Int
        let storeUrl: String?
        let message: LocalizedTextDTO?
    }

    func toDomain() -> ServiceStatus {
        ServiceStatus(
            maintenance: Maintenance(active: maintenance.active, message: maintenance.message?.toDomain()),
            update: update.map {
                AppUpdate(
                    required: $0.required,
                    recommended: $0.recommended,
                    minVersion: $0.minVersion,
                    recommendedVersion: $0.recommendedVersion,
                    latestVersion: $0.latestVersion,
                    remindAfterDays: $0.remindAfterDays,
                    storeUrl: $0.storeUrl,
                    message: $0.message?.toDomain()
                )
            }
        )
    }
}
