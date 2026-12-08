import AmistadCore
import Foundation

/// Un dato del perfil en pantalla.
public enum ProfileField: Hashable, Sendable {
    case name
    case phone
    case birthDate
}

/// El perfil como se escribe en pantalla, con las mismas reglas que aplica la API al guardar.
///
/// Lo usan «Completar perfil» y «Mi cuenta». Valida al guardar, no mientras la persona escribe. Un celular nuevo
/// también tiene que servirle a la API para unirse a un grupo (`ContactPhone`: de 10 a 15 dígitos), que es más
/// estricta que la de guardar; uno ya guardado que no la cumple no impide guardar lo demás: solo se pide corregirlo
/// al editarlo.
public struct ProfileForm: Hashable, Sendable {
    public var name = ""
    public var phone = ""
    public var birthDate: CalendarDay?
    public var language: Language = .es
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
        language = me.language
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
        if !phone.isEmpty, phone.range(of: #"^\+?[0-9 ()-]{7,25}$"#, options: .regularExpression) == nil {
            problems[.phone] = "Escribe un celular válido."
        } else if !phone.isEmpty, phone != savedPhone, !ContactPhone.isValid(phone) {
            problems[.phone] = "Escribe un celular de 10 dígitos, o con la lada del país."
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
        let phone = trimmedPhone
        if phone != (me?.phone ?? "") {
            changes.phone = phone.isEmpty ? .clear : .set(phone)
        }
        if birthDate != me?.birthDate {
            changes.birthDate = birthDate.map { .set($0) } ?? .clear
        }
        if let me, language != me.language {
            changes.language = language
        }
        return changes
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPhone: String {
        phone.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// El texto que se muestra cuando guardar falla.
func saveFailureMessage(_ error: any Error) -> String {
    let error = AppError(error)
    switch error.reason {
    case .offline, .maintenance, .updateRequired, .unauthenticated, .sessionUnverified:
        return error.message
    case .failed:
        return "No pudimos guardar tus datos. Inténtalo de nuevo."
    }
}
