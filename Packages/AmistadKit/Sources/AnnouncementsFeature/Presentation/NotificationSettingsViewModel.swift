import AmistadCore
import Foundation
import Observation

/// Qué notificaciones recibo. El permiso se pide aquí, cuando la persona lo decide.
@MainActor
@Observable
public final class NotificationSettingsViewModel {
    /// Mis preferencias. Nunca queda vacío: aunque no haya áreas, está el recordatorio de eventos.
    public private(set) var state: ViewState<NotificationChoices> = .loading
    /// Lo último que falló con las preferencias ya en pantalla: guardar un cambio o volver a cargarlas.
    public private(set) var problem: AppError?

    private let repository: any NotificationPreferencesRepository
    private let session: any SessionStatus
    private let permissions: any NotificationPermissions

    public init(
        repository: any NotificationPreferencesRepository,
        session: any SessionStatus,
        permissions: any NotificationPermissions
    ) {
        self.repository = repository
        self.session = session
        self.permissions = permissions
    }

    public var isSignedIn: Bool { session.isSignedIn }

    /// El permiso del teléfono: decide si se ofrece activarlo o ir a Ajustes.
    public var permission: NotificationPermission { permissions.permission }

    /// El mensaje del aviso amarillo, si algo falló.
    public var errorMessage: String? {
        state.error?.message ?? problem?.message
    }

    /// Se llama al abrir la pantalla y cada vez que cambia la sesión.
    public func refresh() async {
        await permissions.refreshPermission()
        if session.isSignedIn {
            await load()
        }
    }

    public func requestPermission() async {
        await permissions.requestPermission()
    }

    /// Cambia en pantalla de inmediato; si la API no lo guarda, regresa a como estaba.
    public func setEventReminders(_ value: Bool) async {
        guard let previous = state.value else { return }
        state = .loaded(previous.with(eventReminders: value))
        do {
            apply(try await repository.update(eventReminders: value, categories: [:]))
        } catch {
            if let current = state.value {
                state = .loaded(current.with(eventReminders: previous.eventReminders))
            }
            problem = AppError(error)
        }
    }

    public func setCategory(_ id: String, enabled value: Bool) async {
        guard let previous = state.value else { return }
        state = .loaded(previous.with(category: id, enabled: value))
        do {
            apply(try await repository.update(eventReminders: nil, categories: [id: value]))
        } catch {
            if let current = state.value {
                state = .loaded(current.with(category: id, enabled: previous.isEnabled(id)))
            }
            problem = AppError(error)
        }
    }

    private func load() async {
        do {
            apply(try await repository.preferences())
        } catch {
            if state.value == nil {
                state.fail(with: error)
            } else {
                problem = AppError(error)
            }
        }
    }

    private func apply(_ preferences: NotificationPreferences) {
        state = .loaded(NotificationChoices(preferences))
        problem = nil
    }
}

/// Mis preferencias como se ven en pantalla.
public struct NotificationChoices: Equatable, Sendable {
    public let eventReminders: Bool
    public let categories: [CategoryChoice]

    init(_ preferences: NotificationPreferences) {
        eventReminders = preferences.eventReminders
        categories = preferences.categories.map {
            CategoryChoice(id: $0.categoryId, name: $0.name.localized, isOn: $0.enabled)
        }
    }

    private init(eventReminders: Bool, categories: [CategoryChoice]) {
        self.eventReminders = eventReminders
        self.categories = categories
    }

    func with(eventReminders value: Bool) -> NotificationChoices {
        NotificationChoices(eventReminders: value, categories: categories)
    }

    func with(category id: String, enabled value: Bool) -> NotificationChoices {
        NotificationChoices(
            eventReminders: eventReminders,
            categories: categories.map { $0.id == id ? CategoryChoice(id: $0.id, name: $0.name, isOn: value) : $0 }
        )
    }

    func isEnabled(_ id: String) -> Bool {
        categories.first { $0.id == id }?.isOn ?? true
    }
}

/// Un área de avisos con su interruptor.
public struct CategoryChoice: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// Si el interruptor está encendido.
    public let isOn: Bool
}
