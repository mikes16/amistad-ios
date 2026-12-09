import Foundation
import Testing
@testable import AmistadCore

/// Ir y volver de hexadecimal: la huella de un sha256 y la llave de una cuenta en el nombre de un archivo.
@Suite("Hexadecimal")
struct HexTests {
    @Test func bytesGoAndComeBack() {
        let data = Data([0x00, 0x0F, 0xA5, 0xFF])
        #expect(Hex.encode(data) == "000fa5ff")
        #expect(Hex.decode("000fa5ff") == data)
        #expect(Hex.decode("000FA5FF") == data, "Mayúsculas también")
    }

    @Test func aTextGoesAndComesBackAsUTF8() {
        let key = "cuenta-ñ 1"
        #expect(Hex.decodeText(Hex.encode(text: key)) == key)
        #expect(Hex.encode(text: "ab") == "6162")
    }

    @Test func whatIsNotHexadecimalIsNothing() {
        for text in ["", "abc", "zz", "0g", "6"] {
            #expect(Hex.decode(text) == nil, "\(text)")
        }
        #expect(Hex.decodeText("ff") == nil, "No es UTF-8")
    }
}
