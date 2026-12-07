import AccountFeature
import AmistadCore
import RegistrationFeature
import SwiftUI

/// Un boleto compartido, con la hoja de «Iniciar sesión» que abre «Guardar en mis boletos» sin sesión.
///
/// Ni Registro ni Cuenta saben uno del otro: aquí se unen. La hoja va con `gatedSheet`, para que «Completar
/// perfil» espere a que se cierre; al cerrarse con sesión, el boleto se guarda solo (`signInClosed()`): guardar un
/// pase no pide el perfil completo.
struct SharedTicketSlot: View {
    @Environment(AppContainer.self) private var container
    @State private var model: SharedTicketViewModel
    private let openTickets: () -> Void

    init(model: SharedTicketViewModel, openTickets: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.openTickets = openTickets
    }

    var body: some View {
        SharedTicketScreen(model: model, openTickets: openTickets)
            .gatedSheet(item: $model.sheet) { _ in
                SignInScreen(model: container.makeSignIn())
            }
            .onChange(of: model.sheet) { _, sheet in
                if sheet == nil {
                    Task { await model.signInClosed() }
                }
            }
    }
}
