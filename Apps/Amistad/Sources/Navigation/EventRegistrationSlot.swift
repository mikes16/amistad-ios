import AccountFeature
import AmistadCore
import RegistrationFeature
import SwiftUI

/// La barra de registro al pie del detalle de un evento, con las hojas que abre.
///
/// Ni Eventos ni Registro saben de «Entrar» ni de las rutas: aquí se unen. Sin sesión, «Registrarme» abre
/// «Entrar»; ya con sesión, el perfil completo y sin hojas encima (`isAccountReady`), sigue solo al registro.
/// Las dos hojas van con `gatedSheet`, para que «Completar perfil» espere a que se cierren.
struct EventRegistrationSlot: View {
    @Environment(AppContainer.self) private var container
    @State private var model: RegistrationBarViewModel
    /// Abre una ruta en la pila del detalle.
    private let push: (AppRoute) -> Void

    init(model: RegistrationBarViewModel, push: @escaping (AppRoute) -> Void) {
        _model = State(initialValue: model)
        self.push = push
    }

    var body: some View {
        RegistrationBar(model: model, openRegistration: { push(.registration($0)) })
            .gatedSheet(item: $model.sheet) { sheet in
                switch sheet {
                case .signIn:
                    SignInScreen(model: container.makeSignIn())
                case .register:
                    RegistrationFlowScreen(
                        model: container.makeRegistrationFlow(model.event),
                        openRegistration: { id in
                            model.sheet = nil
                            push(.registrationID(id))
                        }
                    )
                }
            }
            .onChange(of: container.profile.isAccountReady, initial: true) { _, isReady in
                if isReady {
                    model.continueAfterSignIn()
                }
            }
    }
}
