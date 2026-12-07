import AccountFeature
import AmistadDesign
import SwiftUI

@main
struct ServidoresApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.container)
                .amistadTheme(.servidores, dark: true)
        }
    }
}

/// Servidores: la app de quienes reciben a la gente en la entrada.
///
/// Por ahora es una sola pantalla, sin rutas: la entrada sin sesión, la explicación si la cuenta no tiene
/// permiso y, con permiso, la bienvenida con el permiso de notificaciones. «Mi cuenta» se abre desde ahí.
/// Las pantallas de la entrada (Hoy, escanear, taquilla) llegan en el paso 7 del plan, y con ellas su
/// `AppRoute`.
struct RootView: View {
    @Environment(AppContainer.self) private var container

    var body: some View {
        NavigationStack {
            StaffWelcomeScreen(
                model: container.makeStaffWelcome(),
                signIn: container.makeSignIn(),
                makeAccount: { container.makeAccount() }
            )
        }
        .accountGate(container.profile)
    }
}

#Preview {
    RootView()
        .environment(AppContainer.preview)
        .amistadTheme(.servidores, dark: true)
}
