import AccountFeature
import FamilyFeature
import SwiftUI

/// «¿Eres tú?» con la hoja que abre «Sí, soy yo» sin sesión: «Entrar».
///
/// Familia no sabe de «Entrar» ni de «Completar perfil»: aquí se unen. Sin sesión, «Sí, soy yo» abre «Entrar»; la
/// pantalla sigue sola a la confirmación cuando la cuenta queda lista (`isAccountReady`: sesión, perfil completo, sin
/// hojas encima). La hoja va con `gatedSheet`, para que «Completar perfil» espere a que se cierre. Se abre en la pila
/// de Inicio (`LinkTarget.Placement.home`), sin hoja de la raíz encima: así «Entrar» es la única hoja.
struct FamilyInvitationSlot: View {
    @Environment(AppContainer.self) private var container
    @State private var model: InvitationViewModel
    private let openFamily: () -> Void
    private let openMyEvents: () -> Void

    /// - Parameter model: la invitación; se usa la primera, las siguientes se descartan (como en toda pantalla).
    init(model: InvitationViewModel, openFamily: @escaping () -> Void, openMyEvents: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.openFamily = openFamily
        self.openMyEvents = openMyEvents
    }

    var body: some View {
        InvitationScreen(model: model, openFamily: openFamily, openMyEvents: openMyEvents)
            .gatedSheet(item: $model.sheet) { sheet in
                switch sheet {
                case .signIn:
                    SignInScreen(model: container.makeSignIn())
                }
            }
            .onChange(of: container.profile.isAccountReady, initial: true) { _, isReady in
                model.accountReadinessChanged(isReady)
            }
    }
}
