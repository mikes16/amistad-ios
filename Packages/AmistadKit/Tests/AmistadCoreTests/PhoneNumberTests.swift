import Testing
@testable import AmistadCore

/// La regla única de la API para un celular (`isValidPhone`, `common/util/phone.ts`), caso por caso.
@Suite("Un celular, con la regla de la API")
struct PhoneNumberTests {
    @Test func whatTheAPIAccepts() {
        let accepted = [
            "8441234567",
            "+52 (844) 123-4567",
            "844.123.4567",
            "844 123 4567",
            "+52 1 844 123 4567",
            "123456789012345",                      // 15 dígitos
            "  8441234567\n",                        // lo de alrededor se recorta
            "\u{3000}844 123 4567\u{FEFF}",          // también los espacios que recorta JavaScript
            "+52 (844) 123 - 45 - 67 0",             // 25 caracteres
            "1234567890" + String(repeating: " ", count: 20),  // más de 25 antes de recortar
        ]
        for phone in accepted {
            #expect(PhoneNumber.isValid(phone), "\(phone)")
        }
    }

    @Test func whatTheAPIRejects() {
        let rejected = [
            "8441234",                               // 7 dígitos: el perfil de antes lo aceptaba
            "844123456",                             // 9 dígitos
            "1234567890123456",                      // 16 dígitos
            "+52 (844) 123 - 45 - 67 00",            // 26 caracteres
            "844\u{A0}123\u{A0}4567",                // un espacio que no es el espacio, por dentro
            "844\t123\t4567",                        // tabuladores por dentro
            "52+8441234567",                         // el + solo va al principio
            "++528441234567",
            "844 123 4567 ext 12",                   // letras
            "844_123_4567",                          // un separador que la API no acepta
            "844/123/4567",
            "٨٤٤١٢٣٤٥٦٧",                             // dígitos que no son 0–9
            "８４４１２３４５６７",                      // dígitos de ancho completo
            "+",
            "",
            "   ",
        ]
        for phone in rejected {
            #expect(!PhoneNumber.isValid(phone), "\(phone)")
        }
    }

    @Test func trimmedLikeJavaScript() {
        #expect(PhoneNumber.trimmed("  844 123 4567\n") == "844 123 4567")
        #expect(PhoneNumber.trimmed("\u{3000}8441234567\u{FEFF}") == "8441234567")
        #expect(PhoneNumber.trimmed("\u{2003}") == "")
        // El espacio duro (U+00A0) también se recorta, como en JavaScript; por dentro no se acepta.
        #expect(PhoneNumber.trimmed("\u{A0}844 123 4567\u{A0}") == "844 123 4567")
        #expect(PhoneNumber.isValid("\u{A0}8441234567\u{A0}"))
        #expect(PhoneNumber.trimmed("844 123") == "844 123", "Lo de adentro se queda")
    }

    @Test func itSaysWhatTheAPISays() {
        #expect(PhoneNumber.problem == "Escribe un celular válido (de 10 a 15 dígitos).")
        #expect(PhoneNumber.maxLength == 25)
        #expect(PhoneNumber.digits == 10...15)
    }
}
