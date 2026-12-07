import AmistadCore
import AmistadDesign
import SwiftUI

public extension View {
    /// Lo que la sesión le pide a toda la app, en su raíz: «Completar perfil» encima de todo mientras a la
    /// cuenta le falte el nombre, y el aviso, una vez, de una sesión que terminó o de una cuenta borrada.
    ///
    /// Revisa el perfil al cambiar la sesión y cada vez que la app vuelve al frente.
    func accountGate(_ model: CompleteProfileViewModel) -> some View {
        modifier(AccountGate(model: model))
    }
}

private struct AccountGate: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: CompleteProfileViewModel

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(get: { model.isRequired }, set: { _ in })) {
                CompleteProfileScreen(model: model)
                    .environment(\.palette, palette)
                    .tint(palette.brand)
                    .preferredColorScheme(colorScheme)
            }
            .alert(
                model.notice?.title ?? "",
                isPresented: Binding(
                    get: { model.notice != nil && !model.isRequired },
                    set: { isPresented in
                        if !isPresented { model.dismissNotice() }
                    }
                ),
                presenting: model.notice
            ) { _ in
                Button("Entendido", role: .cancel) { model.dismissNotice() }
            } message: { notice in
                Text(notice.message)
            }
            .task(id: model.isSignedIn) { await model.check() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await model.check() }
                }
            }
    }
}
