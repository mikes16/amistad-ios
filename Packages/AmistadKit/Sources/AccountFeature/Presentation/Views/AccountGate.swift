import AmistadCore
import AmistadDesign
import SwiftUI

public extension View {
    /// Lo que la sesión le pide a toda la app, en su raíz: «Completar perfil» encima de todo mientras a la
    /// cuenta le falte el nombre, y el aviso, una vez, de una sesión que terminó o de una cuenta borrada.
    ///
    /// Revisa el perfil al cambiar la sesión y cada vez que la app vuelve al frente (y entonces abre una
    /// sesión guardada que no se pudo leer al arrancar). Nunca se presenta encima de otra hoja: las hojas
    /// que la app abre debajo de este modificador van con `gatedSheet` y el perfil espera a que se cierren.
    func accountGate(_ model: CompleteProfileViewModel) -> some View {
        modifier(AccountGate(model: model))
    }

    /// Una hoja que «Completar perfil» respeta: mientras está abierta, o cerrándose, el perfil espera; se
    /// presenta cuando la hoja terminó de cerrarse. Fuera de `accountGate` es una hoja normal.
    func gatedSheet<Sheet: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Sheet
    ) -> some View {
        modifier(GatedSheet(isPresented: isPresented, sheet: content))
    }

    /// Como `gatedSheet(isPresented:content:)`, para una hoja que presenta un valor.
    func gatedSheet<Item: Identifiable, Sheet: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Sheet
    ) -> some View {
        modifier(GatedItemSheet(item: item, sheet: content))
    }
}

private struct AccountGate: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: CompleteProfileViewModel

    func body(content: Content) -> some View {
        content
            // Las hojas de abajo (`gatedSheet`) le avisan al perfil cuando se abren y cuando terminan de cerrarse.
            .environment(model)
            .fullScreenCover(isPresented: Binding(get: { model.isRequired }, set: { _ in })) {
                CompleteProfileScreen(model: model)
                    .environment(\.palette, palette)
                    .tint(palette.brand)
                    .preferredColorScheme(colorScheme)
            }
            .alert(
                model.notice?.title ?? "",
                isPresented: Binding(
                    get: { model.showsNotice },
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
            .task(id: model.sessionGeneration) { await model.check() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await model.becameActive() }
                }
            }
    }
}

private struct GatedSheet<Sheet: View>: ViewModifier {
    @Environment(CompleteProfileViewModel.self) private var gate: CompleteProfileViewModel?
    @State private var id = UUID()
    @Binding var isPresented: Bool
    let sheet: () -> Sheet

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, isPresented in
                if isPresented { gate?.holdPresentation(id) }
            }
            .sheet(
                isPresented: $isPresented,
                onDismiss: {
                    // Terminó de cerrarse. Si ya se volvió a abrir, el perfil sigue esperando.
                    if !isPresented { gate?.releasePresentation(id) }
                },
                content: sheet
            )
    }
}

private struct GatedItemSheet<Item: Identifiable, Sheet: View>: ViewModifier {
    @Environment(CompleteProfileViewModel.self) private var gate: CompleteProfileViewModel?
    @State private var id = UUID()
    @Binding var item: Item?
    let sheet: (Item) -> Sheet

    func body(content: Content) -> some View {
        content
            .onChange(of: item != nil, initial: true) { _, isPresented in
                if isPresented { gate?.holdPresentation(id) }
            }
            .sheet(
                item: $item,
                onDismiss: {
                    // Terminó de cerrarse. Si ya se abrió otra (otro valor), el perfil sigue esperando.
                    if item == nil { gate?.releasePresentation(id) }
                },
                content: sheet
            )
    }
}
