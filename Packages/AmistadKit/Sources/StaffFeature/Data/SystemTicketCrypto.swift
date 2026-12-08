import AmistadAPI
import Foundation

/// La criptografía de los boletos con la de `AmistadAPI` (CryptoKit en Apple, swift-crypto en Linux, en un solo
/// archivo: `Cryptography.swift`).
struct SystemTicketCrypto: TicketCrypto {
    func sha256(_ data: Data) -> Data {
        Hashing.sha256(data)
    }

    func isValidSignature(_ signature: Data, of message: Data, publicKey: Data) -> Bool {
        Signatures.isValidEd25519(signature: signature, message: message, publicKey: publicKey)
    }
}
