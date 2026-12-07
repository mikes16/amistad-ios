import AccountFeature
import AmistadCore
import RegistrationFeature
import SwiftUI

/// La barra de registro al pie del detalle de un evento, con las hojas que abre: «Entrar», el registro (también
/// para aceptar un lugar ofrecido de la lista de espera) y «Anotarme en la lista de espera».
///
/// Ni Eventos ni Registro saben de «Entrar» ni de las rutas: aquí se unen. Sin sesión, «Registrarme» abre
/// «Entrar»; la barra sigue sola al registro cuando la cuenta queda lista (`isAccountReady`: sesión, perfil
/// completo, sin hojas encima) y sus registros ya cargaron. Las dos hojas van con `gatedSheet`, para que
/// «Completar perfil» espere a que se cierren.
///
/// La barra es una sola mientras se ve el evento: si el evento vuelve a cargar con otros datos, recibe los
/// nuevos (`update(_:)`) y conserva su hoja y lo que esperaba.
struct EventRegistrationSlot: View {
    @Environment(AppContainer.self) private var container
    @State private var model: RegistrationBarViewModel
    private let event: Event
    /// Abre una ruta en la pila del detalle.
    private let push: (AppRoute) -> Void

    /// - Parameter model: la barra; se usa la primera, las siguientes se descartan (como en toda pantalla).
    init(event: Event, model: RegistrationBarViewModel, push: @escaping (AppRoute) -> Void) {
        _model = State(initialValue: model)
        self.event = event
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
                        model: container.makeRegistrationFlow(model.event, waitlisted: model.waitlistedSessions),
                        openRegistration: { id in
                            model.sheet = nil
                            push(.registrationID(id))
                        },
                        // No alcanzan los lugares y el evento tiene lista: se cambia esta hoja por la de la lista.
                        joinWaitlist: { sessionId, partySize in
                            model.joinWaitlist(sessionId: sessionId, partySize: partySize)
                        }
                    )
                case .acceptOffer:
                    // El lugar ofrecido de la lista de espera: la función y los lugares son los de la oferta.
                    RegistrationFlowScreen(
                        model: container.makeRegistrationFlow(model.event, offer: model.offer),
                        openRegistration: { id in
                            model.sheet = nil
                            push(.registrationID(id))
                        }
                    )
                case .joinWaitlist:
                    if let join = model.joinModel {
                        WaitlistJoinSheet(model: join)
                    }
                }
            }
            .onChange(of: container.profile.isAccountReady, initial: true) { _, isReady in
                model.accountReadinessChanged(isReady)
            }
            .onChange(of: event) { _, event in
                model.update(event)
            }
    }
}
