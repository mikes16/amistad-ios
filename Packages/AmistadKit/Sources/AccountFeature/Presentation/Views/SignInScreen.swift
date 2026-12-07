import AmistadCore
import AmistadDesign
import SwiftUI

/// Entrada a la cuenta. Se presenta en hoja inferior.
public struct SignInScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: SignInViewModel

    public init(model: SignInViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.s14) {
                Text("Inicia sesión")
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                Text("Con tu cuenta ves tus boletos, tu familia y recibes las notificaciones de la iglesia.")
                    .textStyle(.body)
                    .foregroundStyle(palette.inkMuted)

                if model.allowsDevToken {
                    TextField("Token de desarrollo (dev:…)", text: $model.token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, Space.s14)
                        .frame(minHeight: Size.fieldHeight)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .strokeBorder(palette.borderStrong, lineWidth: 1)
                        }
                    Button("Entrar") {
                        Task {
                            await model.submit()
                            dismiss()
                        }
                    }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                    .disabled(!model.canSubmit)
                } else {
                    Banner("El inicio de sesión estará disponible en la próxima versión.")
                }

                Spacer(minLength: 0)
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.bg)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
    }
}

#Preview("Desarrollo") {
    SignInScreen(model: .preview())
}

#Preview("Publicada") {
    SignInScreen(model: .preview(allowsDevToken: false))
}
