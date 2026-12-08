import AmistadCore
import AmistadDesign
import AuthenticationServices
import SwiftUI

/// Las formas de entrar: «Continuar con Apple» (el botón del sistema, sin cambiarle nada), «Continuar con
/// Google» y, en compilaciones de desarrollo, el token. Las usan la hoja «Iniciar sesión» y la entrada de
/// Servidores. Ver la ficha `SystemButton`.
public struct SignInButtons: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var model: SignInViewModel

    public init(model: SignInViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: Space.s10) {
            if let notice = model.configurationNotice {
                Banner(notice)
            }

            if model.offersApple {
                SignInWithAppleButton(.continue) { request in
                    request.requestedScopes = [.fullName, .email]
                    request.nonce = model.prepareApple()
                } onCompletion: { result in
                    let outcome = AppleSignInResult(result)
                    Task { await model.finishApple(outcome) }
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(maxWidth: .infinity, minHeight: Size.buttonHeight, maxHeight: Size.buttonHeight)
                .disabled(model.isWorking)
            }

            if model.offersGoogle {
                Button {
                    Task { await model.signInWithGoogle() }
                } label: {
                    Text("Continuar con Google")
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(model.isWorking)
            }

            if model.isWorking {
                ProgressView("Entrando…")
                    .tint(palette.inkMuted)
                    .foregroundStyle(palette.inkMuted)
                    .textStyle(.caption)
            }

            if let error = model.errorMessage {
                Banner(error, tone: .warning)
            }

            if model.allowsDevToken {
                DevTokenField(model: model)
            }
        }
    }
}

/// Entrar con un token `dev:<uuid>` contra una API local. Solo en compilaciones de desarrollo.
private struct DevTokenField: View {
    @Environment(\.palette) private var palette
    @Bindable var model: SignInViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            FieldBox(title: "Token de desarrollo", help: "Solo en compilaciones de desarrollo, contra una API local.", problem: nil) {
                TextField("Token de desarrollo", text: $model.token, prompt: Text("dev:…"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button("Entrar con el token") {
                Task { await model.submitDevToken() }
            }
            .buttonStyle(.amistad(.outline, fullWidth: true))
            .disabled(!model.canSubmitDevToken)
        }
        .padding(.top, Space.s8)
    }
}

extension AppleSignInResult {
    /// Lo que entregó la hoja de Apple, sin tipos de AuthenticationServices.
    init(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                self = .failed
                return
            }
            let token = credential.identityToken.flatMap { String(data: $0, encoding: .utf8) }
            // Apple manda el nombre solo la primera vez que la persona entra con esta app.
            let name = credential.fullName
                .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
                .flatMap { $0.isEmpty ? nil : $0 }
            self = .credential(identityToken: token, fullName: name)
        case .failure(let error):
            if let error = error as? ASAuthorizationError, error.code == .canceled {
                self = .cancelled
            } else {
                self = .failed
            }
        }
    }
}
