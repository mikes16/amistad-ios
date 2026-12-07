import AmistadCore
import AmistadDesign
import SwiftUI

/// «Completar perfil»: después de entrar, si la cuenta no tiene nombre. Tapa la app hasta que se guarda;
/// la única otra salida es cerrar sesión.
public struct CompleteProfileScreen: View {
    @Environment(\.palette) private var palette
    @Bindable private var model: CompleteProfileViewModel
    @State private var isConfirmingSignOut = false

    /// - Parameter model: el de la app, que vive lo que vive ella (lo comparte con `accountGate`).
    public init(model: CompleteProfileViewModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s16) {
                    VStack(alignment: .leading, spacing: Space.s6) {
                        Text("Completa tu perfil")
                            .textStyle(.titleLg)
                            .foregroundStyle(palette.ink)
                        Text("Lo llenas una vez y sirve para todos tus registros.")
                            .textStyle(.body)
                            .foregroundStyle(palette.inkMuted)
                        if let email = model.email {
                            Text("Entraste como \(email).")
                                .textStyle(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }

                    ProfileFields(form: $model.form, problems: model.problems)

                    if let error = model.errorMessage {
                        Banner(error, tone: .warning)
                    }
                }
                .padding(.horizontal, Space.s20)
                .padding(.vertical, Space.s16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.bg)
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await model.save() }
                } label: {
                    if model.isSaving {
                        ProgressView()
                            .tint(palette.onBrand)
                    } else {
                        Text("Guardar y continuar")
                    }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(model.isSaving || model.isSigningOut)
                .padding(.horizontal, Space.s20)
                .padding(.vertical, Space.s12)
                .background(palette.bg)
                .overlay(alignment: .top) {
                    Rectangle().fill(palette.border).frame(height: 1)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // Mientras se da de baja el teléfono se ve que trabaja, y no se puede tocar otra vez.
                    Button {
                        isConfirmingSignOut = true
                    } label: {
                        if model.isSigningOut {
                            HStack(spacing: Space.s8) {
                                ProgressView()
                                Text("Cerrando sesión…")
                            }
                        } else {
                            Text("Cerrar sesión")
                        }
                    }
                    .disabled(model.isSigningOut)
                }
            }
            .confirmationDialog("¿Cerrar sesión?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
                Button("Cerrar sesión", role: .destructive) {
                    Task { await model.signOut() }
                }
            } message: {
                Text("Tu perfil queda sin completar. Lo puedes llenar la próxima vez que entres.")
            }
        }
        .interactiveDismissDisabled()
    }
}

#Preview("Recién creada") {
    CompleteProfileScreen(model: .preview())
}

#Preview("Con nombre de Apple") {
    CompleteProfileScreen(model: .preview(suggestedName: "Ana Torres"))
}
