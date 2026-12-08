import Testing
@testable import AmistadCore

@Suite("Un celular para que te contacten")
struct ContactPhoneTests {
    @Test func whatTheAPIAcceptsWritten() {
        for phone in ["8441234567", "+52 (844) 123-4567", "844.123.4567", "844 123 4567", "+52 1 844 123 4567", "123456789012345", "844\u{A0}123\u{A0}4567"] {
            #expect(ContactPhone.isValid(phone), "\(phone)")
        }
    }

    @Test func whatTheAPIRejectsWritten() {
        let rejected = [
            "8441234",                       // 7 dígitos: lo guarda «Mi cuenta», pero no sirve para unirse
            "1234567890123456",              // 16 dígitos
            "844 123 4567 ext 12",           // letras
            "844_123_4567",                  // un carácter que la API no acepta
            "٨٤٤١٢٣٤٥٦٧",                     // dígitos que no son 0–9
            "８４４１２３４５６７",              // dígitos de ancho completo
            String(repeating: "1", count: 10) + String(repeating: " ", count: 16),  // más de 25 caracteres
            "",
        ]
        for phone in rejected {
            #expect(!ContactPhone.isValid(phone), "\(phone)")
        }
    }

    @Test func theNumberAloneIsWhatIsCheckedOnTheProfile() {
        #expect(ContactPhone.hasValidDigits("844-123-4567"))
        #expect(ContactPhone.hasValidDigits("(844) 123 4567 cel"), "Del perfil solo cuentan los dígitos")
        #expect(!ContactPhone.hasValidDigits("8441234"))
        #expect(!ContactPhone.hasValidDigits("+52 1 844 123 4567 999"), "16 dígitos")
    }

    @Test func trimmedLikeJavaScript() {
        #expect(ContactPhone.trimmed("  844 123 4567\n") == "844 123 4567")
        #expect(ContactPhone.trimmed("\u{3000}8441234567\u{FEFF}") == "8441234567")
        #expect(ContactPhone.trimmed("\u{2003}") == "")
    }
}
