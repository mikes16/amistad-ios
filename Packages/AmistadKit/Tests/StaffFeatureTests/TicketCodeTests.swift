import AmistadCore
import Foundation
import Testing
@testable import StaffFeature

/// Vectores hechos con el mismo algoritmo que la API (`modules/tickets/ticket-codes.ts`, con `node:crypto`): la llave
/// de desarrollo (`dev`, pública: su semilla está en el código de la API) y una «rotada» (`k2`) hecha igual con otra
/// semilla. El código real y su `codeHash` salieron de la API corriendo en local.
enum Vectors {
    /// La llave `dev` tal como la manda `staffMe.ticketKeys`.
    static let devKey = TicketKey(
        keyId: "dev", algorithm: "Ed25519", publicKey: "SXrOILlAGt3rbeqDjTTtHJ-hNZLiMjPXzJbqH6HTWVw",
        pem: "-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEASXrOILlAGt3rbeqDjTTtHJ+hNZLiMjPXzJbqH6HTWVw=\n-----END PUBLIC KEY-----\n",
        isCurrent: true
    )
    /// Una llave anterior que la API sigue aceptando (rotación).
    static let rotatedKey = TicketKey(
        keyId: "k2", algorithm: "Ed25519", publicKey: "TkmV1imzeg1LE4wj0P4gtlwN5x9QPL5mmbCJL4ul6RM", pem: "", isCurrent: false
    )

    /// El boleto real de un registro de dos personas (API local, llave de desarrollo) y su huella en `staffRoster`.
    static let real = "AMS1.dev.YFJ9Q9-hUCosqsyUDuDCtA.eR42nUQS9kVJBiV7PhizKcv1mSaPOB_RLhRv14Ujjh0tZ1Ka-p2pEonvwQnqCXCArM9SJfu7MMMo4OTzpVDPAA"
    static let realHash = "IjR52zavYvJhkA76r5zs210DxK7sysPHIzUIhhhPif4"

    /// Firmado con `dev`, aleatorio 00 01 02 … 0f.
    static let dev = "AMS1.dev.AAECAwQFBgcICQoLDA0ODw.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ"
    static let devHash = "As-7tfz80-YTpYpQIVbOb8nepX0X2cpigOvYwodiH_M"
    /// Firmado con la llave rotada `k2`.
    static let rotated = "AMS1.k2.__79_Pv6-fj39vX08_Lx8A.UpaCJsLPBfVY_Yv5MPkmW_5H1MmAbm0CKBbuwWaM3KKToYOGOYNINTkkEvDwk0vXZIuWmTdwQoidk6u0dCtWCg"
    static let rotatedHash = "0_3-sclOeMJjssxhNB8Aq3twjMoWsbWIPDwfoOrkE9c"

    static let verifier = TicketVerifier(keys: [devKey, rotatedKey], crypto: SystemTicketCrypto())

    /// El código con el carácter `index` de la parte `part` (0 = `AMS1`, 1 = llave, 2 = aleatorio, 3 = firma)
    /// cambiado por otro del mismo alfabeto.
    static func changing(_ code: String, part: Int, at index: Int) -> String {
        var parts = code.split(separator: ".").map { Array($0) }
        let old = parts[part][index]
        parts[part][index] = old == "A" ? "B" : (old == "a" ? "b" : (old == "0" ? "1" : (part == 1 ? "z" : "A")))
        return parts.map { String($0) }.joined(separator: ".")
    }
}

@Suite("Servidores: el código del boleto, su firma y su huella")
struct TicketCodeTests {
    @Test func theRealCodeFromTheAPIIsSignedAndHashesLikeTheRoster() {
        #expect(Vectors.verifier.check(Vectors.real) == .signed(TicketCode(Vectors.real)!, codeHash: Vectors.realHash))
        #expect(Vectors.real.count == 118)
    }

    @Test func aCodeSignedWithTheCurrentOrARotatedKeyIsSigned() {
        #expect(Vectors.verifier.check(Vectors.dev) == .signed(TicketCode(Vectors.dev)!, codeHash: Vectors.devHash))
        #expect(Vectors.verifier.check(Vectors.rotated) == .signed(TicketCode(Vectors.rotated)!, codeHash: Vectors.rotatedHash))
    }

    @Test func theHashIsTheOneComputedApart() {
        // Calculados con `createHash('sha256').update(code, 'utf8').digest('base64url')`, como `ticketCodeHash`.
        let crypto = SystemTicketCrypto()
        let verifier = TicketVerifier(keys: [], crypto: crypto)
        #expect(verifier.codeHash(of: "") == "47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU")
        #expect(verifier.codeHash(of: "AMS1.ñ") == "JN35wzt92AUwu98C3ulSKGVhUL0UUn4cML-OMfQv-24")
        #expect(verifier.codeHash(of: Vectors.real) == Vectors.realHash)
    }

    @Test func aKeyThisPhoneDoesNotHaveCannotBeChecked() {
        let onlyDev = TicketVerifier(keys: [Vectors.devKey], crypto: SystemTicketCrypto())
        #expect(onlyDev.check(Vectors.rotated) == .unknownKey("k2"))
        // Sin ninguna llave, tampoco: no es lo mismo que falso.
        #expect(TicketVerifier(keys: [], crypto: SystemTicketCrypto()).check(Vectors.real) == .unknownKey("dev"))
    }

    @Test func aKeyOfAnotherAlgorithmOrNotThirtyTwoBytesIsLikeNoKey() {
        let wrong = [
            TicketKey(keyId: "dev", algorithm: "RSA", publicKey: Vectors.devKey.publicKey, pem: "", isCurrent: true),
            TicketKey(keyId: "k2", algorithm: "Ed25519", publicKey: "AAAA", pem: "", isCurrent: false),
        ]
        let verifier = TicketVerifier(keys: wrong, crypto: SystemTicketCrypto())
        #expect(verifier.check(Vectors.real) == .unknownKey("dev"))
        #expect(verifier.check(Vectors.rotated) == .unknownKey("k2"))
    }

    @Test(arguments: [2, 3])
    func oneCharacterChangedInTheRandomOrTheSignatureIsForged(part: Int) {
        let length = part == 2 ? 22 : 86
        for index in [0, length / 2, length - 2] {
            let changed = Vectors.changing(Vectors.dev, part: part, at: index)
            #expect(changed != Vectors.dev)
            #expect(Vectors.verifier.check(changed) == .forged, "parte \(part), carácter \(index)")
        }
    }

    @Test func oneCharacterChangedInTheKeyOrThePrefix() {
        // La llave cambiada es otra llave: si no se tiene, no se puede comprobar; si se tiene, la firma no coincide.
        #expect(Vectors.verifier.check(Vectors.changing(Vectors.dev, part: 1, at: 0)) == .unknownKey("zev"))
        let devAsK2 = Vectors.dev.replacingOccurrences(of: "AMS1.dev.", with: "AMS1.k2.")
        #expect(Vectors.verifier.check(devAsK2) == .forged)
        // Otra versión del formato no es un código de Amistad.
        #expect(Vectors.verifier.check(Vectors.dev.replacingOccurrences(of: "AMS1.", with: "AMS2.")) == .malformed)
    }

    @Test func onlyTheCanonicalBase64IsAccepted() {
        // El último carácter de la firma lleva 4 bits de relleno. La API (Node) lee igual «…BQ» y «…BR» y su firma
        // valida; luego no encuentra ese texto en la base y contesta `unknown`. Aquí no se lee: falso de una vez.
        let padded = String(Vectors.dev.dropLast()) + "R"
        #expect(Vectors.verifier.check(padded) == .forged)
        #expect(Base64URL.decode("QQ") == Data([0x41]))
        #expect(Base64URL.decode("QR") == nil)
        #expect(Base64URL.decode("Q") == nil, "Un largo que no da bytes enteros")
        #expect(Base64URL.decode("A") == nil, "Tampoco con ceros")
        #expect(Base64URL.decode("AAAAA") == nil)
        #expect(Base64URL.decode("QQ==") == nil, "Sin relleno")
        #expect(Base64URL.decode("+/") == nil, "base64 normal, no url")
    }

    @Test func base64URLRoundTrips() {
        for length in 0 ... 40 {
            let data = Data((0 ..< length).map { UInt8(($0 * 37 + 11) % 256) })
            let text = Base64URL.encode(data)
            #expect(!text.contains("=") && !text.contains("+") && !text.contains("/"))
            #expect(Base64URL.decode(text) == data)
        }
        #expect(Base64URL.encode(Data([0xFB, 0xFF])) == "-_8")
    }

    @Test(arguments: [
        "",
        "hola",
        "https://somosamistad.org/eventos/obra",
        "AMS1.dev.AAECAwQFBgcICQoLDA0ODw",
        "AMS1.Dev.AAECAwQFBgcICQoLDA0ODw.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ",
        "AMS1.abcdefghi.AAECAwQFBgcICQoLDA0ODw.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ",
        "AMS1..AAECAwQFBgcICQoLDA0ODw.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ",
        "AMS1.dev.AAECAwQFBgcICQoLDA0OD.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ",
        "AMS1.dev.AAECAwQFBgcICQoLDA0ODwA.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ",
        "AMS1.dev.AAECAwQFBgcICQoLDA0ODw.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_B",
        "AMS1.dev.AAECAwQFBgcICQoLDA0ODw.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ.x",
        "AMS1.dev.AAECAwQFBgcICQoLDA0OD=.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ",
        "AMS1.dév.AAECAwQFBgcICQoLDA0ODw.ye2jWKj9BEbFRodR4xK4r10gMjoa0rGCetAVqHBnBUQxH_qobvGMvE0hyB2vvamq6q-ytOlulY17oq1Pc0b_BQ",
    ])
    func formsThatAreNotACode(_ text: String) {
        #expect(TicketCode(text) == nil)
        #expect(Vectors.verifier.check(text) == .malformed)
    }

    @Test func spacesAroundTheReadTextAreDropped() throws {
        let code = try #require(TicketCode("  \(Vectors.dev)\n"))
        #expect(code.text == Vectors.dev)
        #expect(code.keyId == "dev")
        #expect(code.signedText == "AMS1.dev.AAECAwQFBgcICQoLDA0ODw")
        #expect(Vectors.verifier.check(" \(Vectors.dev) ") == .signed(code, codeHash: Vectors.devHash))
    }
}
