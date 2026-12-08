import AmistadCore
import AmistadDesign
import SwiftUI
import UIKit

/// Qué notificaciones recibo. El permiso se pide aquí, cuando la persona lo decide.
public struct NotificationSettingsScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var model: NotificationSettingsViewModel

    public init(model: NotificationSettingsViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        List {
            permissionSection

            if model.isSignedIn {
                if let choices = model.state.value {
                    Section {
                        Toggle("Recordatorios de mis eventos", isOn: Binding(
                            get: { choices.eventReminders },
                            set: { value in Task { await model.setEventReminders(value) } }
                        ))
                        .amistadSwitch()
                    } footer: {
                        Text("Te avisamos antes de los eventos a los que te registraste.")
                    }

                    Section {
                        ForEach(choices.categories) { category in
                            Toggle(category.name, isOn: Binding(
                                get: { category.isOn },
                                set: { value in Task { await model.setCategory(category.id, enabled: value) } }
                            ))
                            .amistadSwitch()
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
        .tint(palette.tint)
        .scrollContentBackground(.hidden)
        .background(palette.bg)
        .navigationTitle("Notificaciones")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.sessionGeneration) { await model.refresh() }
    }

    @ViewBuilder
    private var permissionSection: some View {
        switch model.permissionAction {
        case .enable:
            Section {
                Button("Activar notificaciones") {
                    Task { await model.requestPermission() }
                }
            } footer: {
                Text("Para enterarte de avisos de la iglesia y de cambios en tus eventos.")
            }
        case .openSettings:
            Section {
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            } footer: {
                Text("Las notificaciones están apagadas para Amistad. Enciéndelas en Ajustes.")
            }
        case nil:
            EmptyView()
        }
    }
}

#Preview("Con sesión") {
    NavigationStack {
        NotificationSettingsScreen(model: .preview())
    }
}

#Preview("Sin permiso") {
    NavigationStack {
        NotificationSettingsScreen(model: .preview(permission: .denied))
    }
}

#Preview("Sin sesión") {
    NavigationStack {
        NotificationSettingsScreen(model: .preview(signedIn: false, permission: .notDetermined))
    }
}
