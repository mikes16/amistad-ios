import AmistadCore
import AmistadDesign
import SwiftUI

/// La entrada de Servidores cuando todavía no se ve la app: sin sesión (entrar), cargando, sin permisos (con «Pedir
/// acceso» y mis solicitudes) o si falló. Con permisos, la app muestra Hoy, Eventos y Yo.
///
/// Los botones para entrar (`signIn`) y «Mi cuenta» (`account`) los pone la app: son de Cuenta. Con sesión siempre se
/// puede salir: desde «Mi cuenta» y, mientras carga, si falló o sin permisos, desde aquí mismo.
public struct StaffEntryScreen<SignIn: View, Account: View>: View {
    @Environment(\.palette) private var palette
    @State private var model: StaffEntryViewModel
    @State private var isShowingAccount = false
    private let signIn: () -> SignIn
    private let account: () -> Account

    public init(
        model: StaffEntryViewModel,
        @ViewBuilder signIn: @escaping () -> SignIn,
        @ViewBuilder account: @escaping () -> Account
    ) {
        _model = State(initialValue: model)
        self.signIn = signIn
        self.account = account
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                switch model.stage {
                case .signedOut:
                    signedOut
                case .loading, .ready:
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                    signOutButton("Cerrar sesión")
                case .noAccess:
                    noAccess
                case .failed(let error):
                    Banner(model.failureMessage ?? error.message, tone: .warning)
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
            account()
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
        Text("Recibe a la gente con la lista del evento en tu teléfono, aunque no haya señal, según los permisos que te dio tu líder.")
            .textStyle(.body)
            .foregroundStyle(palette.inkMuted)

        signIn()
            .padding(.top, Space.s14)

        Text("Entra con la misma cuenta que usas en la app Amistad. Solo entran cuentas con permiso; si no tienes, puedes pedirlo.")
            .textStyle(.footnote)
            .foregroundStyle(palette.inkMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    // MARK: - Sin permisos

    @ViewBuilder
    private var noAccess: some View {
        Image(systemName: "lock")
            .font(.system(size: 28, weight: .semibold))
            .foregroundStyle(palette.ink)
            .frame(width: 72, height: 72)
            .background(palette.surfaceTile, in: Circle())
            .accessibilityHidden(true)
        Text("Tu cuenta todavía no tiene permisos")
            .textStyle(.titleMd)
            .foregroundStyle(palette.ink)
        if let offline = model.noAccessOfflineNotice {
            // Lo de arriba sale de lo guardado: sin red no se pudo revisar si hay permisos nuevos.
            Banner(offline, tone: .warning)
            Button("Reintentar") {
                Task { await model.recheck() }
            }
            .buttonStyle(.amistad(.outline, height: .medium))
            .disabled(model.isRechecking)
        }
        Text("Pídele a tu líder de equipo que te dé acceso desde el panel, o pídelo aquí. Te avisamos en cuanto esté listo.")
            .textStyle(.body)
            .foregroundStyle(palette.inkMuted)

        ListRow(title: model.name, subtitle: model.email) {
            Avatar(name: model.name)
        } trailing: {
            EmptyView()
        }
        .amistadCard(padding: Space.s14)

        if let notice = model.requestNotice {
            Banner(notice)
        }
        if let problem = model.requestProblem {
            Banner(problem, tone: .warning)
        }
        if model.hasPendingEntryRequest {
            Button("Solicitud enviada") {}
                .buttonStyle(.amistad(.inverse, fullWidth: true))
                .disabled(true)
        } else {
            Button {
                Task { await model.requestAccess() }
            } label: {
                if model.isRequesting {
                    ProgressView()
                } else {
                    Text("Pedir acceso")
                }
            }
            .buttonStyle(.amistad(.inverse, fullWidth: true))
            .disabled(!model.canRequestAccess)
        }

        if !model.requests.isEmpty {
            VStack(alignment: .leading, spacing: Space.s8) {
                Text("Mis solicitudes")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                VStack(spacing: 0) {
                    ForEach(model.requests) { request in
                        ListRow(title: request.title, subtitle: request.detail) {
                            Image(systemName: request.isPending ? "hourglass" : "doc.text")
                                .foregroundStyle(palette.inkMuted)
                                .frame(width: Size.avatar)
                        } trailing: {
                            StatusTag(request.status, tone: request.isPending ? .warning : .neutral)
                        }
                        .padding(.vertical, Space.s6)
                    }
                }
                .amistadCard(padding: Space.s14)
            }
            .padding(.top, Space.s8)
        }

        Button {
            Task { await model.recheck() }
        } label: {
            if model.isRechecking {
                ProgressView()
            } else {
                Text("Revisar de nuevo")
            }
        }
        .buttonStyle(.amistad(.outline, fullWidth: true))
        .disabled(model.isRechecking)
        .padding(.top, Space.s8)

        signOutButton("Entrar con otra cuenta")
    }

    /// Sale de la cuenta, con lo que tarda la baja del teléfono a la vista. Si hay entradas sin subir, lo dice antes.
    @ViewBuilder
    private func signOutButton(_ title: String) -> some View {
        if let unsent = model.unsentNotice {
            Banner(unsent, tone: .warning)
        }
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
}

#Preview("Sin permisos") {
    NavigationStack {
        StaffEntryScreen(model: .preview(profile: .noAccess)) {
            Text("Botones para entrar")
        } account: {
            Text("Mi cuenta")
        }
    }
    .amistadTheme(.servidores, dark: true)
}
