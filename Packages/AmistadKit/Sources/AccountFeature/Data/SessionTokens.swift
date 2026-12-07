import AmistadAPI
import Foundation

/// El token de la sesión para el cliente de la API: lo pide antes de cada llamada y avisa si la API lo rechaza.
///
/// No guarda nada: le pregunta a la sesión con los dos closures que arma `AccountFeature.tokenProvider(for:)`.
struct SessionTokens: AccessTokenProviding {
    let token: @Sendable () async -> String?
    let rejected: @Sendable (String) async -> Void

    func accessToken() async -> String? {
        await token()
    }

    func tokenRejected(_ token: String) async {
        await rejected(token)
    }
}
