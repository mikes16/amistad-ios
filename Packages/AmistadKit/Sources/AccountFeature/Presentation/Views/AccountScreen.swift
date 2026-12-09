import AmistadCore
import AmistadDesign
import SwiftUI

/// «Mi cuenta»: mis datos, cerrar sesión y borrar la cuenta. Se llega desde «Más» y, en Servidores, desde la entrada
/// y la pestaña «Yo». Lo pendiente que se revisa en otra pantalla (en Servidores, un cobro sin confirmar) lleva ahí
/// (`openReview`).
///
/// «Cerrar sesión» está siempre, también mientras cargan mis datos o si no se pudieron cargar; «Borrar mi
/// cuenta» necesita mis datos.
public struct AccountScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    /// La hoja de «Iniciar sesión con Apple», para confirmar antes de borrar una cuenta con Apple.
    @Environment(\.authorizationController) private var authorizationController
    @State private var model: AccountViewModel
    @State private var isConfirmingSignOut = false
    @State private var isConfirmingDeletion = false
    private let openReview: ((String) -> Void)?

    /// - Parameter openReview: abre lo pendiente (`PendingReview.id`); sin él, no se ofrece.
    public init(model: AccountViewModel, openReview: ((String) -> Void)? = nil) {
        _model = State(initialValue: model)
        self.openReview = openReview
    }

    public var body: some View {
        content
            .background(palette.bg)
            .navigationTitle("Mi cuenta")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: model.sessionGeneration) { await model.load() }
            .onChange(of: model.isSignedIn) { _, signedIn in
                // La sesión terminó (aquí o porque venció): no queda cuenta que mostrar.
                if !signedIn { dismiss() }
            }
            .confirmationDialog("¿Cerrar sesión?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
                Button("Cerrar sesión", role: .destructive) {
                    Task { await model.signOut() }
                }
            } message: {
                Text(model.signOutMessage)
            }
            .confirmationDialog("¿Borrar tu cuenta?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                Button("Borrar mi cuenta", role: .destructive) {
                    let apple = AppleIDConfirmation(controller: authorizationController)
                    Task { await model.deleteAccount(confirmingWith: apple) }
                }
            } message: {
                Text(model.deletionMessage)
            }
            .alert(
                AppleConfirmationProblem().title,
                isPresented: Binding(
                    get: { model.appleProblem != nil },
                    set: { isPresented in
                        if !isPresented { model.appleProblem = nil }
                    }
                ),
                presenting: model.appleProblem
            ) { _ in
                Button("Borrar de todos modos", role: .destructive) {
                    Task { await model.deleteWithoutApple() }
                }
                Button("Cancelar", role: .cancel) {}
            } message: { problem in
                Text(problem.message)
            }
            .alert(
                DeletionBlocked.title,
                isPresented: Binding(
                    get: { model.deletionBlocked != nil },
                    set: { isPresented in
                        if !isPresented { model.deletionBlocked = nil }
                    }
                ),
                presenting: model.deletionBlocked
            ) { _ in
                Button("Entendido", role: .cancel) {}
            } message: { blocked in
                Text(blocked.message)
            }
            .alert(
                "No se pudo completar",
                isPresented: Binding(
                    get: { model.errorMessage != nil },
                    set: { isPresented in
                        if !isPresented { model.errorMessage = nil }
                    }
                ),
                presenting: model.errorMessage
            ) { _ in
                Button("Entendido", role: .cancel) {}
            } message: { message in
                Text(message)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading, .empty:
            VStack(spacing: Space.s20) {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                reviews
                signOutButton
            }
            .padding(Space.s20)
        case .failed(let error):
            VStack(spacing: Space.s14) {
                Banner(error.message, tone: .warning)
                Button("Reintentar") {
                    Task { await model.load() }
                }
                .buttonStyle(.amistad(.outline, height: .medium))
                Spacer()
                reviews
                signOutButton
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .loaded(let me):
            form(me)
        }
    }

    /// Lo pendiente que se revisa en otra pantalla: un botón a cada uno.
    @ViewBuilder
    private var reviews: some View {
        if let openReview, !model.pendingReviews.isEmpty {
            VStack(spacing: Space.s8) {
                ForEach(model.pendingReviews) { review in
                    Button(review.label) { openReview(review.id) }
                        .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                }
            }
        }
    }

    /// «Cerrar sesión», con lo que tarda la baja del teléfono a la vista.
    private var signOutButton: some View {
        Button {
            isConfirmingSignOut = true
        } label: {
            HStack(spacing: Space.s8) {
                if model.isSigningOut {
                    ProgressView()
                    Text("Cerrando sesión…")
                } else {
                    Text("Cerrar sesión")
                }
            }
        }
        .buttonStyle(.amistad(.outline, fullWidth: true))
        .disabled(model.isSigningOut)
    }

    private func form(_ me: Me) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s20) {
                HStack(spacing: Space.s12) {
                    Avatar(name: me.name.isEmpty ? "A" : me.name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(me.name.isEmpty ? "Mi cuenta" : me.name)
                            .textStyle(.bodyStrong)
                            .foregroundStyle(palette.ink)
                        if let email = model.email {
                            Text("Entras con \(email)")
                                .textStyle(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                }

                ProfileFields(form: $model.form, problems: model.problems)

                VStack(spacing: Space.s8) {
                    if model.didSave && !model.hasChanges {
                        Banner("Guardamos tus datos.")
                    }
                    Button {
                        Task { await model.save() }
                    } label: {
                        if model.isSaving {
                            ProgressView()
                                .tint(palette.onBrand)
                        } else {
                            Text("Guardar cambios")
                        }
                    }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                    .disabled(!model.canSave || model.isSigningOut)
                    if model.hasChanges {
                        Button("Deshacer cambios") { model.discardChanges() }
                            .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    }
                }

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                reviews
                signOutButton

                VStack(alignment: .leading, spacing: Space.s6) {
                    Button(role: .destructive) {
                        isConfirmingDeletion = true
                    } label: {
                        HStack(spacing: Space.s8) {
                            if model.isDeleting {
                                ProgressView()
                            }
                            Text("Borrar mi cuenta")
                                .textStyle(.label)
                        }
                        .foregroundStyle(palette.warningText)
                        .frame(minHeight: Size.touchMin)
                    }
                    .disabled(model.isDeleting || model.isSigningOut)
                    Text("Se borran tu perfil y tus datos de contacto. No se puede mientras tengas lugares en eventos que no han terminado.")
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }

                // En Servidores, que no tiene «Más».
                if !model.legal.isEmpty {
                    LegalLinksView(model.legal)
                }
            }
            .padding(Space.s20)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.load() }
    }
}

#Preview("Mi cuenta") {
    NavigationStack {
        AccountScreen(model: .preview())
    }
}

#Preview("Con Apple") {
    NavigationStack {
        AccountScreen(model: .preview(linked: [.apple]))
    }
}

#Preview("Con lugares en eventos") {
    NavigationStack {
        AccountScreen(model: .preview(deletion: .blocked(registrations: 2, waitlistEntries: 1)))
    }
}
