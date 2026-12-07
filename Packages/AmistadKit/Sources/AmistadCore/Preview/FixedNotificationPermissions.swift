import Foundation

/// Un permiso fijo, para vistas previas y pruebas.
@MainActor
public final class FixedNotificationPermissions: NotificationPermissions {
    public var permission: NotificationPermission
    /// Lo que queda después de `requestPermission()`.
    public var afterRequest: NotificationPermission
    public private(set) var requestCount = 0

    public init(_ permission: NotificationPermission, afterRequest: NotificationPermission = .authorized) {
        self.permission = permission
        self.afterRequest = afterRequest
    }

    public func refreshPermission() async {}

    public func requestPermission() async {
        requestCount += 1
        permission = afterRequest
    }
}
