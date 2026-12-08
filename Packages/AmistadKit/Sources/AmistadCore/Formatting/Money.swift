import Foundation

/// El dinero va en centavos enteros de punta a punta: lo que se escribe en pesos se convierte sin flotantes, y se
/// escribe con `Fmt.money`.
public enum Money {
    /// El monto más grande que acepta la API (1 000 000 de pesos), en centavos.
    public static let limit = 100_000_000

    /// Lo escrito en pesos, en centavos: «1,250.50», «1250.5», «$1,250», «0» o «.50». `nil` si no es un monto: vacío,
    /// con letras, negativo, con más de dos decimales, con las comas de los miles mal puestas o más grande que
    /// `limit`.
    public static func cents(fromPesos text: String, limit: Int = Money.limit) -> Int? {
        var text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("$") {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        let parts = text.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        guard !text.isEmpty, parts.count <= 2 else { return nil }
        let whole = parts[0]
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= 2, fraction.allSatisfy(isDigit), !(whole.isEmpty && fraction.isEmpty) else { return nil }
        guard let pesos = whole.isEmpty ? 0 : Self.pesos(whole) else { return nil }
        let rest = fraction.isEmpty ? 0 : Int(fraction)! * (fraction.count == 1 ? 10 : 1)
        let (scaled, overflow) = pesos.multipliedReportingOverflow(by: 100)
        guard !overflow else { return nil }
        let (total, overflowed) = scaled.addingReportingOverflow(rest)
        guard !overflowed, total <= limit else { return nil }
        return total
    }

    /// Centavos como se escriben para editar, sin signo de pesos: «1,250.50», «1,250», «0».
    public static func pesosText(_ cents: Int) -> String {
        Fmt.money(cents).replacingOccurrences(of: "$", with: "")
    }

    /// Los pesos enteros: dígitos sin comas, o con las comas de los miles bien puestas («1,250», «12,500,000»).
    private static func pesos(_ text: Substring) -> Int? {
        let groups = text.split(separator: ",", omittingEmptySubsequences: false)
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isDigit) }) else { return nil }
        if groups.count > 1 {
            guard groups[0].count <= 3, groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        return Int(groups.joined())
    }

    private static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }
}
