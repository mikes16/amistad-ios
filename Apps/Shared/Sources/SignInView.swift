import AmistadDesign
import SwiftUI

/// Entrada a la cuenta.
///
/// El inicio de sesión real es con Supabase Auth y todavía no está conectado: faltan la dirección del
/// proyecto y su llave pública. Mientras tanto, en compilaciones de desarrollo se puede entrar con un token
/// `dev:<uuid>` contra una API local que tenga `AUTH_DEV_TOKENS=true`.
struct SignInView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.s14) {
                Text("Inicia sesión")
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                Text("Con tu cuenta ves tus boletos, tu familia y recibes las notificaciones de la iglesia.")
                    .textStyle(.body)
                    .foregroundStyle(palette.inkMuted)

                #if DEBUG
                TextField("Token de desarrollo (dev:…)", text: $token)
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
                    let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        await environment.signIn(token: value)
                        dismiss()
                    }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #else
                Banner("El inicio de sesión estará disponible en la próxima versión.")
                #endif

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
