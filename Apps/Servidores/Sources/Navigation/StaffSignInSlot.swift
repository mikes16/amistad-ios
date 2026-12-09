import AccountFeature
import AmistadDesign
import SwiftUI

/// Los botones para entrar de la entrada de Servidores, con su view model guardado en un `@State`.
///
/// `SignInButtons` no lo guarda (lo recibe con `@Bindable`): si lo hiciera el `body` de la raíz, cada redibujo haría
/// otro, y al volver de la hoja de Apple (cambia `scenePhase` y se redibuja) la respuesta llegaría a uno sin el
/// `nonce` que se pidió: «No pudimos iniciar sesión».
struct StaffSignInSlot: View {
    @State private var model: SignInViewModel

    /// - Parameter model: se usa el primero; los siguientes se descartan (como en toda pantalla).
    init(model: SignInViewModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: Space.s14) {
            SignInButtons(model: model)
            LegalLinksView(model.legal)
        }
    }
}
