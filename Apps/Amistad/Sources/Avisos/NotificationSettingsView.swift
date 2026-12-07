import AmistadAPI
import AmistadDesign
import SwiftUI
import UIKit

@MainActor
final class NotificationSettingsModel: ObservableObject {
    @Published private(set) var categories: [CategoryNotificationPreference] = []
    @Published private(set) var enabled: [String: Bool] = [:]
    @Published private(set) var eventReminders = true
    @Published private(set) var isLoaded = false
    @Published private(set) var errorMessage: String?

    func load(api: GraphQLClient) async {
        do {
            apply(try await api.notificationPreferences())
            errorMessage = nil
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// Cambia en pantalla de inmediato; si la API no lo guarda, regresa a como estaba.
    func setEventReminders(_ value: Bool, api: GraphQLClient) async {
        let previous = eventReminders
        eventReminders = value
        do {
            apply(try await api.updateNotificationPreferences(eventReminders: value))
        } catch {
            eventReminders = previous
            errorMessage = error.userMessage
        }
    }

    func setCategory(_ id: String, enabled value: Bool, api: GraphQLClient) async {
        let previous = enabled[id]
        enabled[id] = value
        do {
            apply(try await api.updateNotificationPreferences(categories: [id: value]))
        } catch {
            enabled[id] = previous
            errorMessage = error.userMessage
        }
    }

    private func apply(_ preferences: NotificationPreferences) {
        categories = preferences.categories
        enabled = Dictionary(
            preferences.categories.map { ($0.categoryId, $0.enabled) },
            uniquingKeysWith: { _, last in last }
        )
        eventReminders = preferences.eventReminders
        isLoaded = true
        errorMessage = nil
    }
}

/// Qué notificaciones recibo. El permiso se pide aquí, cuando la persona lo decide.
struct NotificationSettingsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var push: PushManager
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @StateObject private var model = NotificationSettingsModel()

    var body: some View {
        List {
            permissionSection

            if session.isSignedIn {
                if model.isLoaded {
                    Section {
                        Toggle("Recordatorios de mis eventos", isOn: Binding(
                            get: { model.eventReminders },
                            set: { value in Task { await model.setEventReminders(value, api: environment.api) } }
                        ))
                    } footer: {
                        Text("Te avisamos antes de los eventos a los que te registraste.")
                    }

                    Section {
                        ForEach(model.categories) { category in
                            Toggle(category.name.localized, isOn: Binding(
                                get: { model.enabled[category.categoryId] ?? true },
                                set: { value in
                                    Task { await model.setCategory(category.categoryId, enabled: value, api: environment.api) }
                                }
                            ))
                        }
                    } header: {
                        Text("Avisos por área")
                    } footer: {
                        Text("Los avisos para toda la iglesia y los de tus registros llegan siempre.")
                    }
                } else if model.errorMessage == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }

                if let message = model.errorMessage {
                    Section {
                        Banner(message, tone: .warning)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
            } else {
                Section {
                    Banner("Inicia sesión para recibir notificaciones y elegir cuáles quieres.")
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .tint(palette.brand)
        .scrollContentBackground(.hidden)
        .background(palette.bg)
        .navigationTitle("Notificaciones")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.isSignedIn) {
            await push.refreshAuthorization()
            if session.isSignedIn {
                await model.load(api: environment.api)
            }
        }
    }

    @ViewBuilder
    private var permissionSection: some View {
        switch push.authorization {
        case .notDetermined:
            Section {
                Button("Activar notificaciones") {
                    Task { await push.requestPermission() }
                }
            } footer: {
                Text("Para enterarte de avisos de la iglesia y de cambios en tus eventos.")
            }
        case .denied:
            Section {
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            } footer: {
                Text("Las notificaciones están apagadas para Amistad. Enciéndelas en Ajustes.")
            }
        default:
            EmptyView()
        }
    }
}
