import AmistadCore
import AmistadDesign
import SwiftUI

/// «Más»: mi cuenta, mi familia, avisos y notificaciones, y los textos legales.
///
/// «Mi cuenta», «Mi familia», «Mis eventos», «Mis boletos», «Avisos» y «Notificaciones» son filas de navegación del
/// sistema. La pantalla no sabe a dónde llevan: la app le da el valor de ruta de cada una (`Route`) y su
/// `NavigationStack` decide qué abrir. Sin sesión, la fila de la cuenta abre «Iniciar sesión» y «Mi familia», «Mis
/// eventos» y «Mis boletos» no aparecen.
public struct MoreScreen<Route: Hashable>: View {
    @Environment(\.palette) private var palette
    @State private var model: MoreViewModel
    @State private var isSigningIn = false
    private let accountRoute: Route
    private let familyRoute: Route?
    private let myEventsRoute: Route?
    private let myTicketsRoute: Route?
    private let announcementsRoute: Route
    private let notificationsRoute: Route
    private let makeSignIn: () -> SignInViewModel

    public init(
        model: MoreViewModel,
        accountRoute: Route,
        familyRoute: Route? = nil,
        myEventsRoute: Route? = nil,
        myTicketsRoute: Route? = nil,
        announcementsRoute: Route,
        notificationsRoute: Route,
        makeSignIn: @escaping () -> SignInViewModel
    ) {
        _model = State(initialValue: model)
        self.accountRoute = accountRoute
        self.familyRoute = familyRoute
        self.myEventsRoute = myEventsRoute
        self.myTicketsRoute = myTicketsRoute
        self.announcementsRoute = announcementsRoute
        self.notificationsRoute = notificationsRoute
        self.makeSignIn = makeSignIn
    }

    public var body: some View {
        List {
            Section {
                if let account = model.account {
                    NavigationLink(value: accountRoute) {
                        ListRow(title: account.title, subtitle: account.subtitle) {
                            Avatar(name: account.avatarName)
                        } trailing: {
                            EmptyView()
                        }
                    }
                    if let familyRoute, model.isSignedIn {
                        NavigationLink("Mi familia", value: familyRoute)
                    }
                } else {
                    Button("Iniciar sesión") {
                        isSigningIn = true
                    }
                }
            }

            if model.showsMyRegistrations, myEventsRoute != nil || myTicketsRoute != nil {
                Section {
                    if let myEventsRoute {
                        NavigationLink("Mis eventos", value: myEventsRoute)
                    }
                    if let myTicketsRoute {
                        NavigationLink("Mis boletos", value: myTicketsRoute)
                    }
                }
            }

            Section {
                NavigationLink("Avisos", value: announcementsRoute)
                NavigationLink("Notificaciones", value: notificationsRoute)
            }

            if !model.legal.isEmpty {
                let legal = model.legal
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
        // «Completar perfil» espera a que esta hoja termine de cerrarse.
        .gatedSheet(isPresented: $isSigningIn) {
            SignInScreen(model: makeSignIn())
        }
        // Al volver de «Mi cuenta» la fila muestra lo que se acaba de guardar.
        .onAppear { Task { await model.load() } }
        .onChange(of: model.sessionGeneration) { _, _ in
            Task { await model.load() }
        }
    }
}

#Preview("Con sesión") {
    NavigationStack {
        MoreScreen(model: .preview(), accountRoute: 0, familyRoute: 3, announcementsRoute: 1, notificationsRoute: 2, makeSignIn: { .preview() })
    }
}

#Preview("Sin sesión") {
    NavigationStack {
        MoreScreen(model: .preview(signedIn: false), accountRoute: 0, announcementsRoute: 1, notificationsRoute: 2, makeSignIn: { .preview() })
    }
}
