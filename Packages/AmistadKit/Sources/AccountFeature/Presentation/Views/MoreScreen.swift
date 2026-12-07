import AmistadCore
import AmistadDesign
import SwiftUI

/// «Más»: mi cuenta, avisos y notificaciones, y los textos legales.
///
/// «Avisos» y «Notificaciones» son filas de navegación del sistema. La pantalla no sabe a dónde llevan:
/// la app le da el valor de ruta de cada una (`Route`) y su `NavigationStack` decide qué abrir.
public struct MoreScreen<Route: Hashable>: View {
    @Environment(\.palette) private var palette
    @State private var model: MoreViewModel
    @State private var isSigningIn = false
    private let announcementsRoute: Route
    private let notificationsRoute: Route
    private let makeSignIn: () -> SignInViewModel

    public init(
        model: MoreViewModel,
        announcementsRoute: Route,
        notificationsRoute: Route,
        makeSignIn: @escaping () -> SignInViewModel
    ) {
        _model = State(initialValue: model)
        self.announcementsRoute = announcementsRoute
        self.notificationsRoute = notificationsRoute
        self.makeSignIn = makeSignIn
    }

    public var body: some View {
        List {
            Section {
                if model.isSignedIn {
                    if let account = model.account {
                        ListRow(title: account.title, subtitle: account.subtitle) {
                            Avatar(name: account.avatarName)
                        } trailing: {
                            EmptyView()
                        }
                    }
                    Button("Cerrar sesión", role: .destructive) {
                        Task { await model.signOut() }
                    }
                } else {
                    Button("Iniciar sesión") {
                        isSigningIn = true
                    }
                }
            }

            Section {
                NavigationLink("Avisos", value: announcementsRoute)
                NavigationLink("Notificaciones", value: notificationsRoute)
            }

            if let legal = model.legal {
                Section {
                    if let privacy = legal.privacyURL {
                        Link("Aviso de privacidad", destination: privacy)
                    }
                    if let terms = legal.termsURL {
                        Link("Términos y condiciones", destination: terms)
                    }
                }
            }

            Section {
                LabeledContent("Versión", value: model.version)
            }
        }
        .tint(palette.brandText)
        .scrollContentBackground(.hidden)
        .background(palette.bg)
        .navigationTitle("Más")
        .sheet(isPresented: $isSigningIn) {
            SignInScreen(model: makeSignIn())
        }
        .task(id: model.isSignedIn) { await model.load() }
    }
}

#Preview("Con sesión") {
    NavigationStack {
        MoreScreen(model: .preview(), announcementsRoute: 1, notificationsRoute: 2, makeSignIn: { .preview() })
    }
}

#Preview("Sin sesión") {
    NavigationStack {
        MoreScreen(model: .preview(signedIn: false), announcementsRoute: 1, notificationsRoute: 2, makeSignIn: { .preview() })
    }
}
