import AmistadCore
import AmistadDesign
import SwiftUI

/// Servidores: la app de quienes reciben a la gente en la entrada.
///
/// Por ahora es la base: tema oscuro, sesión, registro del teléfono para notificaciones y el estado del
/// acceso. Las pantallas de la entrada (Hoy, escanear, taquilla) se construyen sobre esto.
public struct StaffWelcomeScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: StaffWelcomeViewModel
    @State private var isSigningIn = false
    private let makeSignIn: () -> SignInViewModel

    public init(model: StaffWelcomeViewModel, makeSignIn: @escaping () -> SignInViewModel) {
        _model = State(initialValue: model)
        self.makeSignIn = makeSignIn
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s14) {
            Text(model.today)
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)

            if model.isSignedIn {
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
            if model.isSignedIn {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Salir") {
                        Task { await model.signOut() }
                    }
                }
            }
        }
        .sheet(isPresented: $isSigningIn) {
            SignInScreen(model: makeSignIn())
                .amistadTheme(.servidores, dark: true)
        }
        .task(id: model.isSignedIn) { await model.load() }
    }

    @ViewBuilder
    private var signedIn: some View {
        Text(model.greeting)
            .textStyle(.titleLg)
            .foregroundStyle(palette.ink)

        if let access = model.access {
            Banner(access.message, tone: access == .active ? .info : .warning)
        } else if let error = model.state.error {
            Banner(error.message, tone: .warning)
            Button("Reintentar") {
                Task { await model.load() }
            }
            .buttonStyle(.amistad(.outline, height: .medium))
        } else {
            ProgressView()
        }

        if model.offersNotifications {
            Button("Activar notificaciones") {
                Task { await model.requestNotifications() }
            }
            .buttonStyle(.amistad(.inverse, fullWidth: true))
        }
    }
}

#Preview("Con acceso") {
    NavigationStack {
        StaffWelcomeScreen(model: .preview(), makeSignIn: { .preview() })
    }
    .amistadTheme(.servidores, dark: true)
}

#Preview("Sin sesión") {
    NavigationStack {
        StaffWelcomeScreen(model: .preview(signedIn: false), makeSignIn: { .preview() })
    }
    .amistadTheme(.servidores, dark: true)
}
