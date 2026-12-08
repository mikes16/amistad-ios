import Foundation
import Testing
@testable import AmistadCore

@Suite("Dinero: pesos a centavos sin flotantes")
struct MoneyTests {
    @Test(arguments: [
        ("250", 25000),
        ("250.5", 25050),
        ("250.50", 25050),
        ("0.01", 1),
        (".5", 50),
        ("12.", 1200),
        ("1,250.75", 125_075),
        ("$1,250", 125_000),
        ("$ 1250.10", 125_010),
        ("  99  ", 9900),
        ("12,500,000", 1_250_000_000),
        ("0", 0),
        ("1,000,000", 100_000_000),
    ])
    func whatIsWrittenInPesos(text: String, cents: Int) {
        #expect(Money.cents(fromPesos: text, limit: 2_000_000_000) == cents)
    }

    @Test(arguments: [
        "", " ", "$", ".", "abc", "-5", "1.234", "1,25", "12,3456", "1,,000", ",100", "1.2.3", "1e3", "١٢", "12 50",
        "99999999999999999999999",
    ])
    func whatIsNotAnAmount(text: String) {
        #expect(Money.cents(fromPesos: text) == nil)
    }

    @Test func nothingAboveTheLimitOfTheAPI() {
        #expect(Money.cents(fromPesos: "1,000,000") == 100_000_000)
        #expect(Money.cents(fromPesos: "1,000,000.01") == nil)
    }

    @Test func centsAreWrittenToEdit() {
        #expect(Money.pesosText(125_050) == "1,250.50")
        #expect(Money.pesosText(25000) == "250")
        #expect(Money.pesosText(0) == "0")
        for cents in [1, 99, 100, 25050, 125_000, 99_999_999] {
            #expect(Money.cents(fromPesos: Money.pesosText(cents)) == cents, "\(cents)")
        }
    }
}

@Suite("Una llave por acción, repetida sin respuesta")
struct RetryKeyTests {
    @Test func theSameActionWithoutAnswerRepeatsItsKeyAndAnAnswerSpendsIt() {
        var count = 0
        var keys = RetryKey<String> {
            count += 1
            return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", count))!
        }
        let first = keys.key(for: "vender")
        #expect(keys.isPending)
        #expect(keys.key(for: "vender") == first, "Sin respuesta: la misma")
        #expect(keys.key(for: "otra cosa") != first, "Otros datos: otra")
        let other = keys.key(for: "otra cosa")
        keys.answered("otra cosa")
        #expect(!keys.isPending)
        #expect(keys.key(for: "otra cosa") != other, "Contestada: la siguiente lleva otra")
    }
}
