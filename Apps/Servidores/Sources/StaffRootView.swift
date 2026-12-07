import AmistadAPI
import AmistadDesign
import SwiftUI

/// Servidores: la app de quienes reciben a la gente en la entrada.
///
/// Por ahora es la base: tema oscuro, sesión, registro del teléfono para notificaciones y el estado del
/// acceso. Las pantallas de la entrada (Hoy, escanear, taquilla) se construyen sobre esto.
struct StaffRootView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var push: PushManager
    @Environment(\.palette) private var palette

    @State private var me: Me?
    @State private var errorMessage: String?
    @State private var isSigningIn = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.s14) {
                Text(Fmt.longDay(Date()))
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)

                if session.isSignedIn {
                    signedIn
                } else {
                    Text("Servidores")
                        .textStyle(.titleLg)
                        .foregroundStyle(palette.ink)
                    Text("Entra con tu cuenta de Amistad para ver los eventos donde sirves.")
                        .textStyle(.body)
                        .foregroundStyle(palette.inkMuted)
                    Button("Iniciar sesión") {
                        isSigningIn = true
                    }
                    .buttonStyle(.amistad(.inverse, fullWidth: true))
                }

                Spacer(minLength: 0)
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.bg)
            .toolbar {
                if session.isSignedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Salir") {
                            Task { await environment.signOut() }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isSigningIn) {
            SignInView()
                .amistadTheme(.servidores, dark: true)
        }
        .task(id: session.isSignedIn) { await load() }
    }

    @ViewBuilder
    private var signedIn: some View {
        Text(greeting)
            .textStyle(.titleLg)
            .foregroundStyle(palette.ink)

        if let me {
            if me.hasStaffAccess {
                Banner("Tu acceso está activo. Aquí vas a ver los eventos de hoy.")
            } else {
                Banner("Todavía no tienes acceso a ningún evento. Pídelo a tu coordinador.", tone: .warning)
            }
        } else if let errorMessage {
            Banner(errorMessage, tone: .warning)
            Button("Reintentar") {
                Task { await load() }
            }
            .buttonStyle(.amistad(.outline, height: .medium))
        } else {
            ProgressView()
        }

        if push.authorization == .notDetermined {
            Button("Activar notificaciones") {
                Task { await push.requestPermission() }
            }
            .buttonStyle(.amistad(.inverse, fullWidth: true))
        }
    }

    private var greeting: String {
        guard let name = me?.firstName, !name.isEmpty else { return "Hola" }
        return "Hola, \(name)"
    }

    private func load() async {
        guard session.isSignedIn else {
            me = nil
            return
        }
        do {
            me = try await environment.api.me()
            errorMessage = nil
        } catch {
            errorMessage = error.userMessage
        }
    }
}
