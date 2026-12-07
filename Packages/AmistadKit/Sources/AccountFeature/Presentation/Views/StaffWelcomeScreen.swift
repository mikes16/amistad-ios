import AmistadCore
import AmistadDesign
import SwiftUI

/// Servidores: la app de quienes reciben a la gente en la entrada.
///
/// Sin sesión pide entrar; con sesión y sin permisos de servidor lo explica; con permisos muestra la base
/// de hoy (tema oscuro, registro del teléfono y el estado del acceso). Las pantallas de la entrada (Hoy,
/// escanear, taquilla) se construyen sobre esto en el paso 7.
///
/// Con sesión siempre se puede salir: desde «Mi cuenta» y, mientras carga o si falló, desde aquí mismo.
public struct StaffWelcomeScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: StaffWelcomeViewModel
    @State private var signIn: SignInViewModel
    @State private var isShowingAccount = false
    private let makeAccount: () -> AccountViewModel

    public init(
        model: StaffWelcomeViewModel,
        signIn: SignInViewModel,
        makeAccount: @escaping () -> AccountViewModel
    ) {
        _model = State(initialValue: model)
        _signIn = State(initialValue: signIn)
        self.makeAccount = makeAccount
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                switch model.stage {
                case .signedOut:
                    signedOut
                case .loading:
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                    signOutButton("Cerrar sesión")
                case .noAccess(let me):
                    noAccess(me)
                case .ready:
                    ready
                case .failed(let error):
                    Banner(error.message, tone: .warning)
                    Button("Reintentar") {
                        Task { await model.load() }
                    }
                    .buttonStyle(.amistad(.outline, height: .medium))
                    signOutButton("Cerrar sesión")
                        .padding(.top, Space.s8)
                }
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .toolbar {
            if model.isSignedIn {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingAccount = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Mi cuenta")
                }
            }
        }
        .navigationDestination(isPresented: $isShowingAccount) {
            AccountScreen(model: makeAccount())
        }
        .task(id: model.sessionGeneration) { await model.load() }
        .onChange(of: scenePhase) { _, phase in
            // A lo mejor ya le dieron permisos desde el panel.
            if phase == .active {
                Task { await model.load() }
            }
        }
    }

    // MARK: - Sin sesión

    @ViewBuilder
    private var signedOut: some View {
        Text("Amistad SLW · Servidores")
            .overlineStyle()
            .foregroundStyle(palette.inkMuted)
        Text("La app del equipo que sirve.")
            .textStyle(.titleLg)
            .foregroundStyle(palette.ink)
        Text("Escanea boletos, recibe a la gente y cobra en puerta, según los permisos que te dio tu líder.")
            .textStyle(.body)
            .foregroundStyle(palette.inkMuted)

        SignInButtons(model: signIn)
            .padding(.top, Space.s14)

        Text("Entra con la misma cuenta que usas en la app Amistad. Solo entran cuentas con permiso.")
            .textStyle(.footnote)
            .foregroundStyle(palette.inkMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    // MARK: - Sin permisos

    @ViewBuilder
    private func noAccess(_ me: Me) -> some View {
        Image(systemName: "lock")
            .font(.system(size: 28, weight: .semibold))
            .foregroundStyle(palette.ink)
            .frame(width: 72, height: 72)
            .background(palette.surfaceTile, in: Circle())
            .accessibilityHidden(true)
        Text("Tu cuenta todavía no tiene permisos")
            .textStyle(.titleMd)
            .foregroundStyle(palette.ink)
        Text("Pídele a tu líder de equipo que te dé acceso desde el panel.")
            .textStyle(.body)
            .foregroundStyle(palette.inkMuted)

        ListRow(title: me.name.isEmpty ? "Mi cuenta" : me.name, subtitle: me.email) {
            Avatar(name: me.name.isEmpty ? "A" : me.name)
        } trailing: {
            EmptyView()
        }
        .amistadCard(padding: Space.s14)

        Button {
            Task { await model.recheck() }
        } label: {
            if model.isRechecking {
                ProgressView()
            } else {
                Text("Revisar de nuevo")
            }
        }
        .buttonStyle(.amistad(.inverse, fullWidth: true))
        .disabled(model.isRechecking)
        .padding(.top, Space.s8)

        signOutButton("Entrar con otra cuenta")
    }

    /// Sale de la cuenta, con lo que tarda la baja del teléfono a la vista.
    private func signOutButton(_ title: String) -> some View {
        Button {
            Task { await model.signOut() }
        } label: {
            HStack(spacing: Space.s8) {
                if model.isSigningOut {
                    ProgressView()
                    Text("Cerrando sesión…")
                } else {
                    Text(title)
                }
            }
        }
        .buttonStyle(.amistad(.outline, fullWidth: true))
        .disabled(model.isSigningOut)
    }

    // MARK: - Con permisos

    @ViewBuilder
    private var ready: some View {
        Text(model.today)
            .overlineStyle()
            .foregroundStyle(palette.inkMuted)
        Text(model.greeting)
            .textStyle(.titleLg)
            .foregroundStyle(palette.ink)
        Banner("Tu acceso está activo. Aquí vas a ver los eventos de hoy.")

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
        StaffWelcomeScreen(model: .preview(), signIn: .preview(), makeAccount: { .preview() })
    }
    .amistadTheme(.servidores, dark: true)
}

#Preview("Sin permisos") {
    NavigationStack {
        StaffWelcomeScreen(model: .preview(staff: false), signIn: .preview(), makeAccount: { .preview() })
    }
    .amistadTheme(.servidores, dark: true)
}

#Preview("Sin sesión") {
    NavigationStack {
        StaffWelcomeScreen(model: .preview(signedIn: false), signIn: .preview(allowsDevToken: false), makeAccount: { .preview() })
    }
    .amistadTheme(.servidores, dark: true)
}
