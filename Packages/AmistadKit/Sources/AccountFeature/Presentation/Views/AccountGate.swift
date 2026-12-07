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
    /// Al revés, mientras tapa la app (`isCovering`), la app no abre hojas: espera a que termine.
    func accountGate(_ model: CompleteProfileViewModel) -> some View {
        modifier(AccountGate(model: model))
    }

    /// Una hoja que «Completar perfil» respeta: mientras está abierta, o cerrándose, el perfil espera; se
    /// presenta cuando la hoja terminó de cerrarse. Fuera de `accountGate` es una hoja normal.
    ///
    /// El perfil nunca se queda esperando para siempre: la hoja también lo suelta si su vista desaparece,
    /// y un segundo después de cerrarse si SwiftUI no avisó que terminó (`onDismiss`).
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

/// Lo más que tarda en cerrarse una pantalla presentada. Pasado esto, si SwiftUI no avisó, se da por cerrada.
private let dismissalAllowance: Duration = .seconds(1)

private struct AccountGate: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: CompleteProfileViewModel

    func body(content: Content) -> some View {
        content
            // Las hojas de abajo (`gatedSheet`) le avisan al perfil cuando se abren y cuando terminan de cerrarse.
            .environment(model)
            .fullScreenCover(
                isPresented: Binding(get: { model.isRequired }, set: { _ in }),
                onDismiss: { model.coverDismissed() }
            ) {
                CompleteProfileScreen(model: model)
                    .environment(\.palette, palette)
                    .tint(palette.brand)
                    .preferredColorScheme(colorScheme)
            }
            .onChange(of: model.isRequired, initial: true) { _, isRequired in
                if isRequired { model.coverPresented() }
            }
            // Red de seguridad: si SwiftUI no avisa que la pantalla terminó de cerrarse, la app no se queda
            // sin poder abrir hojas.
            .task(id: model.isRequired) { @MainActor in
                guard !model.isRequired else { return }
                try? await Task.sleep(for: dismissalAllowance)
                if !Task.isCancelled, !model.isRequired { model.coverDismissed() }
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
            .modifier(GateHold(id: id, isPresented: isPresented))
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
            .modifier(GateHold(id: id, isPresented: item != nil))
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

/// La retención de una hoja sobre «Completar perfil»: la toma al abrirse y la suelta, además de al
/// terminar de cerrarse (`onDismiss`, en la hoja), cuando su vista desaparece y, como red de seguridad, un
/// segundo después de que la hoja se cierra si `onDismiss` no llegó.
private struct GateHold: ViewModifier {
    @Environment(CompleteProfileViewModel.self) private var gate: CompleteProfileViewModel?
    let id: UUID
    let isPresented: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, isPresented in
                if isPresented { gate?.holdPresentation(id) }
            }
            .onAppear {
                if isPresented { gate?.holdPresentation(id) }
            }
            .onDisappear {
                gate?.releasePresentation(id)
            }
            .task(id: isPresented) { @MainActor in
                guard !isPresented else { return }
                try? await Task.sleep(for: dismissalAllowance)
                if !Task.isCancelled { gate?.releasePresentation(id) }
            }
    }
}
