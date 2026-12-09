import AmistadCore
import Foundation

/// El perfil como se escribe en pantalla, con las mismas reglas que aplica la API al guardar.
///
/// Lo usan «Completar perfil» y «Mi cuenta». Valida al guardar, no mientras la persona escribe. El celular, con la
/// regla única de la API (`PhoneNumber`), solo si cambió: uno ya guardado que no la cumple (de antes de la regla) no
/// impide guardar lo demás, igual que en la API, que solo lo pide otra vez al editarlo.
public struct ProfileForm: Hashable, Sendable {
    public var name = ""
    public var phone = ""
    public var birthDate: CalendarDay?
    /// El celular como estaba guardado.
    public private(set) var savedPhone: String?

    /// La primera fecha de nacimiento que acepta la API.
    public static let earliestBirthDate = CalendarDay(year: 1900, month: 1, day: 1)
    /// Donde abre el selector de fecha cuando todavía no hay una: un año cercano al esperado, no hoy.
    public static let suggestedBirthDate = CalendarDay(year: 1990, month: 1, day: 1)

    public init() {}

    public init(_ me: Me) {
        name = me.name
        phone = me.phone ?? ""
        savedPhone = me.phone
        birthDate = me.birthDate
    }

    /// Lo que está mal, por dato, con el texto que va debajo del campo. Vacío si se puede guardar.
    public func problems(today: CalendarDay) -> [ProfileField: String] {
        var problems: [ProfileField: String] = [:]
        let name = trimmedName
        if name.isEmpty {
            problems[.name] = "Escribe tu nombre."
        } else if name.utf16.count > 200 {
            problems[.name] = "El nombre es demasiado largo."
        }
        let phone = trimmedPhone
        if !phone.isEmpty, phone != savedPhone.map(PhoneNumber.trimmed), !PhoneNumber.isValid(phone) {
            problems[.phone] = PhoneNumber.problem
        }
        if let birthDate, birthDate > today || birthDate < Self.earliestBirthDate {
            problems[.birthDate] = "La fecha de nacimiento no es válida."
        }
        return problems
    }

    /// Lo que cambió respecto a cómo está guardado (`me`). Un celular o una fecha que se vacían se borran.
    public func changes(from me: Me?) -> ProfileChanges {
        var changes = ProfileChanges()
        let name = trimmedName
        if name != me?.name {
            changes.name = name
        }
        // Recortado los dos, como al revisarlo: un celular guardado con espacios alrededor no es un cambio si no se toca.
        let phone = trimmedPhone
        if phone != PhoneNumber.trimmed(me?.phone ?? "") {
            changes.phone = phone.isEmpty ? .clear : .set(phone)
        }
        if birthDate != me?.birthDate {
            changes.birthDate = birthDate.map { .set($0) } ?? .clear
        }
        return changes
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Recortado como lo recorta la API.
    private var trimmedPhone: String {
        PhoneNumber.trimmed(phone)
    }
}

/// Lo que la API no aceptó al guardar, por dato (`ProfileRejected`), para mostrarlo junto a su campo. `nil` si la falla
/// no es de un dato.
func rejectedFields(_ error: any Error) -> [ProfileField: String]? {
    (error as? ProfileRejected).map(\.fields)
}

/// El texto que se muestra cuando guardar falla.
func saveFailureMessage(_ error: any Error) -> String {
    let error = AppError(error)
    switch error.reason {
    case .offline, .maintenance, .updateRequired, .unauthenticated, .sessionUnverified:
        return error.message
    case .failed:
        return error.codeMessage ?? "No pudimos guardar tus datos. Inténtalo de nuevo."
    }
}
