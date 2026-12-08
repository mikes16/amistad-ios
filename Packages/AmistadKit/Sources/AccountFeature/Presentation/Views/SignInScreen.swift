import AmistadCore
import AmistadDesign
import SwiftUI

/// «Iniciar sesión», en hoja inferior: Apple y Google. Se cierra sola al entrar; cerrar la hoja de Apple o
/// de Google no es un error.
public struct SignInScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: SignInViewModel

    public init(model: SignInViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s14) {
                    Text("Inicia sesión")
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                    Text("Con tu cuenta te registras a eventos, ves tus boletos y recibes los avisos de la iglesia.")
                        .textStyle(.body)
                        .foregroundStyle(palette.inkMuted)

                    SignInButtons(model: model)
                        .padding(.top, Space.s8)

                    Text("Al continuar aceptas el aviso de privacidad.")
                        .textStyle(.footnote)
                        .foregroundStyle(palette.inkMuted)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                    LegalLinksView(model.legal)
                }
                .padding(Space.s20)
            }
            .background(palette.bg)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: model.didSignIn) { _, signedIn in
            if signedIn { dismiss() }
        }
    }
}

#Preview("Apple y Google") {
    SignInScreen(model: .preview(allowsDevToken: false))
}

#Preview("Sin configurar, en desarrollo") {
    SignInScreen(model: .preview(providers: [], allowsDevToken: true))
}

#Preview("Sin configurar, publicada") {
    SignInScreen(model: .preview(providers: [], allowsDevToken: false))
}
