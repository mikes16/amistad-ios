import AmistadCore
import Foundation
import Observation

/// Lo que la pantalla de notificaciones ofrece sobre el permiso del teléfono.
public enum PermissionAction: Equatable, Sendable {
    /// «Activar notificaciones»: todavía no se ha preguntado.
    case enable
    /// «Abrir Ajustes»: la persona las apagó.
    case openSettings
}

/// Qué notificaciones recibo. El permiso se pide aquí, cuando la persona lo decide.
@MainActor
@Observable
public final class NotificationSettingsViewModel {
    /// Mis preferencias. Nunca queda vacío: aunque no haya áreas, está el recordatorio de eventos. Las de
    /// otra sesión no se muestran: cuenta como cargando.
    public var state: ViewState<NotificationChoices> {
        loadedGeneration == session.generation ? loadedState : .loading
    }
    /// Lo último que falló con las preferencias ya en pantalla: guardar un cambio o volver a cargarlas.
    public private(set) var problem: AppError?

    private var loadedState: ViewState<NotificationChoices> = .loading
    /// De qué sesión es `loadedState`.
    private var loadedGeneration: Int?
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

    /// Cambia con cada entrada y cada salida: la pantalla vuelve a cargar.
    public var sessionGeneration: Int { session.generation }

    /// El permiso del teléfono.
    public var permission: NotificationPermission { permissions.permission }

    /// Qué se ofrece sobre el permiso: activarlo, ir a Ajustes o nada (con permiso, o con un estado que la
    /// app no conoce).
    public var permissionAction: PermissionAction? {
        switch permissions.permission {
        case .notDetermined:
            return .enable
        case .denied:
            return .openSettings
        case .authorized, .unknown:
            return nil
        }
    }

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
        let generation = session.generation
        loadedState = .loaded(previous.with(eventReminders: value))
        do {
            let saved = try await repository.update(eventReminders: value, categories: [:])
            guard session.generation == generation else { return }
            apply(saved)
        } catch {
            guard session.generation == generation else { return }
            if let current = loadedState.value {
                loadedState = .loaded(current.with(eventReminders: previous.eventReminders))
            }
            problem = AppError(error)
        }
    }

    public func setCategory(_ id: String, enabled value: Bool) async {
        guard let previous = state.value else { return }
        let generation = session.generation
        loadedState = .loaded(previous.with(category: id, enabled: value))
        do {
            let saved = try await repository.update(eventReminders: nil, categories: [id: value])
            guard session.generation == generation else { return }
            apply(saved)
        } catch {
            guard session.generation == generation else { return }
            if let current = loadedState.value {
                loadedState = .loaded(current.with(category: id, enabled: previous.isEnabled(id)))
            }
            problem = AppError(error)
        }
    }

    private func load() async {
        let generation = session.generation
        if loadedGeneration != generation {
            loadedState = .loading
            loadedGeneration = generation
            problem = nil
        }
        do {
            let preferences = try await repository.preferences()
            // Las preferencias son de cada cuenta: las pedidas con otra sesión se descartan.
            guard session.generation == generation else { return }
            apply(preferences)
        } catch {
            // De otra sesión, o cancelada (no es un error: no dice «No hay conexión» con los datos en pantalla).
            guard session.generation == generation, !isCancellation(error) else { return }
            if loadedState.value == nil {
                loadedState.fail(with: error)
            } else {
                problem = AppError(error)
            }
        }
    }

    private func apply(_ preferences: NotificationPreferences) {
        loadedState = .loaded(NotificationChoices(preferences))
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
