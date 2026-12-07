import AmistadAPI
import Foundation

/// El token de la sesión para el cliente de la API: lo pide antes de cada llamada y le pregunta qué hacer si
/// la API lo rechaza.
///
/// No guarda nada: le pregunta a la sesión con los dos closures que arma `AccountFeature.tokenProvider(for:)`.
struct SessionTokens: AccessTokenProviding {
    let credential: @Sendable () async -> RequestCredential
    let rejected: @Sendable (String) async -> RejectionOutcome

    func accessToken() async -> AccessToken {
        switch await credential() {
        case .token(let token): return .bearer(token)
        case .unavailable: return .unavailable
        case .signedOut: return .signedOut
        }
    }

    func tokenRejected(_ token: String) async -> TokenRejection {
        switch await rejected(token) {
        case .retry(let renewed): return .retry(with: renewed)
        case .sessionEnded: return .sessionEnded
        case .unverified: return .unverified
        }
    }
}
