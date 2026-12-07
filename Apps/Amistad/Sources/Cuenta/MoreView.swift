import AmistadAPI
import AmistadDesign
import SwiftUI

/// «Más»: mi cuenta, avisos y notificaciones, y los textos legales.
struct MoreView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @Environment(\.palette) private var palette
    @State private var me: Me?
    @State private var isSigningIn = false

    var body: some View {
        List {
            Section {
                if session.isSignedIn {
                    if let me {
                        ListRow(title: me.name.isEmpty ? "Mi cuenta" : me.name, subtitle: me.email ?? me.phone) {
                            Avatar(name: me.name.isEmpty ? "A" : me.name)
                        } trailing: {
                            EmptyView()
                        }
                    }
                    Button("Cerrar sesión", role: .destructive) {
                        Task { await environment.signOut() }
                    }
                } else {
                    Button("Iniciar sesión") {
                        isSigningIn = true
                    }
                }
            }

            Section {
                NavigationLink("Avisos") {
                    AnnouncementsView()
                }
                NavigationLink("Notificaciones") {
                    NotificationSettingsView()
                }
            }

            if let texts = environment.config?.texts {
                Section {
                    if let privacy = webURL(texts.privacyUrl) {
                        Link("Aviso de privacidad", destination: privacy)
                    }
                    if let terms = webURL(texts.termsUrl) {
                        Link("Términos y condiciones", destination: terms)
                    }
                }
            }

            Section {
                LabeledContent("Versión", value: AppInfo.version)
            }
        }
        .tint(palette.brandText)
        .scrollContentBackground(.hidden)
        .background(palette.bg)
        .navigationTitle("Más")
        .sheet(isPresented: $isSigningIn) {
            SignInView()
        }
        .task(id: session.isSignedIn) {
            if session.isSignedIn {
                me = try? await environment.api.me()
            } else {
                me = nil
            }
        }
    }
}
