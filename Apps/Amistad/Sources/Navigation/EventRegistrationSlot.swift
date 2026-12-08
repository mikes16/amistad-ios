import AccountFeature
import AmistadCore
import FamilyFeature
import RegistrationFeature
import SwiftUI

/// La barra de registro al pie del detalle de un evento, con las hojas que abre: «Entrar», el registro (también
/// para aceptar un lugar ofrecido de la lista de espera) y «Anotarme en la lista de espera». Dentro del registro,
/// «Agregar a otra persona» abre la hoja de Familia (`RegistrationFlowSlot`).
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
                    RegistrationFlowSlot(
                        flow: container.makeRegistrationFlow(model.event, waitlisted: model.waitlistedSessions),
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

/// El registro en su hoja, con «Agregar a otra persona»: la hoja de Familia encima y, al guardar, la lista del registro
/// vuelve a cargar y la persona nueva queda elegida si cabe (`memberAdded`). Registro y Familia no se conocen: aquí se
/// unen.
private struct RegistrationFlowSlot: View {
    @Environment(AppContainer.self) private var container
    @State private var flow: RegistrationFlowViewModel
    @State private var adding: MemberFormViewModel?
    private let openRegistration: (MyRegistration.ID) -> Void
    private let joinWaitlist: ((String?, Int) -> Void)?

    /// - Parameter flow: el registro; se usa el primero, los siguientes se descartan (como en toda pantalla).
    init(
        flow: RegistrationFlowViewModel,
        openRegistration: @escaping (MyRegistration.ID) -> Void,
        joinWaitlist: ((String?, Int) -> Void)? = nil
    ) {
        _flow = State(initialValue: flow)
        self.openRegistration = openRegistration
        self.joinWaitlist = joinWaitlist
    }

    var body: some View {
        RegistrationFlowScreen(
            model: flow,
            openRegistration: openRegistration,
            addPerson: {
                let flow = flow
                adding = container.makeAddFamilyMember(saved: { member in
                    Task { await flow.memberAdded(member.personId) }
                })
            },
            joinWaitlist: joinWaitlist
        )
        .sheet(item: $adding) { form in
            MemberFormSheet(model: form)
        }
    }
}
