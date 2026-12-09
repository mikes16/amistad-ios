import AmistadCore
import Foundation

/// Mantenimiento y versión sin red, para vistas previas y pruebas: contesta lo que se le dé.
public final class FakeServiceStatusRepository: ServiceStatusRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var status: ServiceStatus
    private var failure: (any Error)?

    public init(_ status: ServiceStatus = ServiceStatus(maintenance: Maintenance(active: false, message: nil), update: nil)) {
        self.status = status
    }

    public func set(_ status: ServiceStatus) {
        lock.withLock { self.status = status; failure = nil }
    }

    public func setFailure(_ error: (any Error)?) {
        lock.withLock { failure = error }
    }

    public func serviceStatus() async throws -> ServiceStatus {
        try lock.withLock {
            if let failure { throw failure }
            return status
        }
    }
}

/// «Ahora no» del aviso de versión recomendada, en memoria.
public final class MemoryUpdateReminders: UpdateReminders, @unchecked Sendable {
    private let lock = NSLock()
    private var dismissed: [String: Date] = [:]

    public init() {}

    public func dismissedAt(version: String) -> Date? {
        lock.withLock { dismissed[version] }
    }

    public func dismiss(version: String, at date: Date) {
        lock.withLock { dismissed[version] = date }
    }
}
