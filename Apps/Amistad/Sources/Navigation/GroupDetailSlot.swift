import AccountFeature
import GroupsFeature
import SwiftUI

/// El detalle de un grupo con las hojas que abre «Quiero unirme»: «Entrar» y la confirmación.
///
/// Grupos no sabe de «Entrar» ni de «Completar perfil»: aquí se unen. Sin sesión, «Quiero unirme» abre «Entrar»; el
/// detalle sigue solo a la confirmación cuando la cuenta queda lista (`isAccountReady`: sesión, perfil completo,
/// sin hojas encima). Las dos hojas van con `gatedSheet`, para que «Completar perfil» espere a que se cierren.
struct GroupDetailSlot: View {
    @Environment(AppContainer.self) private var container
    @State private var model: GroupDetailViewModel

    /// - Parameter model: el detalle; se usa el primero, los siguientes se descartan (como en toda pantalla).
    init(model: GroupDetailViewModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        GroupDetailScreen(model: model)
            .gatedSheet(item: $model.sheet) { sheet in
                switch sheet {
                case .signIn:
                    SignInScreen(model: container.makeSignIn())
                case .join:
                    if let join = model.joinModel {
                        // Si el celular del perfil no sirve, la hoja lleva a «Mi cuenta» a corregirlo.
                        GroupJoinSheet(model: join) {
                            AccountScreen(model: container.makeAccount())
                        }
                    }
                }
            }
            .onChange(of: container.profile.isAccountReady, initial: true) { _, isReady in
                model.accountReadinessChanged(isReady)
            }
    }
}
