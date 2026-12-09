import Foundation

/// Lo que se puede saber, antes de borrar la cuenta, de lo que se lo impediría a la API (`HasActiveRegistrations`), sin
/// borrar nada: la API solo lo dice al intentar, y con una cuenta de Apple intentar es pedirle a la persona que
/// confirme con Apple (un código de un solo uso). Así no se le pide confirmar en balde.
///
/// Es una parte de la regla de `deleteMe`, nunca más estricta que ella: cuenta solo lo que la API también cuenta, con
/// los mismos filtros (registros apartados, confirmados o en lista de espera, de eventos no cancelados que no han
/// terminado —eso ya lo filtra `registrations(scope: upcoming)`—), así que si dice que algo lo impide, la API también
/// lo diría. Lo que no alcanza a ver lo dice la API después: un registro de otra familia en el que todavía tengo lugar
/// (al salir de una familia, los registros con más personas se quedan en ella) y los lugares en lista de espera (una
/// entrada no dice si su evento se canceló o ya terminó).
public struct DeletionCheck: Hashable, Sendable {
    /// Un registro de mi familia, de un evento que no ha terminado.
    public struct Registration: Hashable, Sendable {
        public let id: String
        /// Ocupa lugar (apartado, confirmado o en lista de espera) y su evento no se canceló.
        public let holdsPlaces: Bool
        /// Quiénes tienen lugar en él.
        public let peopleWithPlace: Set<String>

        public init(id: String, holdsPlaces: Bool, peopleWithPlace: Set<String>) {
            self.id = id
            self.holdsPlaces = holdsPlaces
            self.peopleWithPlace = peopleWithPlace
        }
    }

    /// Mi persona.
    public let personId: String
    /// Si cada uno de los demás miembros de mi familia tiene cuenta.
    public let othersHaveAccount: [Bool]
    /// Los registros de mi familia de eventos que no han terminado.
    public let registrations: [Registration]

    public init(personId: String, othersHaveAccount: [Bool], registrations: [Registration]) {
        self.personId = personId
        self.othersHaveAccount = othersHaveAccount
        self.registrations = registrations
    }

    /// Soy el último adulto con cuenta de una familia con más personas: los registros de toda la familia cuentan.
    public var isLastAccountHolder: Bool {
        !othersHaveAccount.isEmpty && !othersHaveAccount.contains(true)
    }

    /// Cuántos registros lo impiden con seguridad: en los que tengo lugar y, si soy el último adulto con cuenta,
    /// todos los de mi familia que ocupan lugar. Cero no asegura que se pueda (ver arriba).
    public var blockingRegistrations: Int {
        registrations.filter { $0.holdsPlaces && (isLastAccountHolder || $0.peopleWithPlace.contains(personId)) }.count
    }
}

/// El código que da Apple cuando la persona confirma con «Iniciar sesión con Apple» justo antes de borrar la cuenta.
/// Dura unos minutos y es de un solo uso: va en una sola llamada a `deleteMe` y nunca se guarda ni se escribe en
/// bitácoras. Al describirlo (en un `print` o en una prueba que falla) no muestra el valor.
public struct AppleAuthorizationCode: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    public var description: String { "AppleAuthorizationCode(…)" }
    public var debugDescription: String { description }
}

/// Lo que pasó al pedirle a la persona que confirme con Apple.
public enum AppleReauthorization: Hashable, Sendable {
    /// Confirmó: el código para revocar el token y el identificador del Apple ID que confirmó (`credential.user`), que
    /// tiene que ser el de la cuenta (`AccountIdentities.isAppleAccount(_:)`).
    case authorized(AppleAuthorizationCode, user: String)
    /// Cerró la hoja de Apple: no se borra nada.
    case cancelled
    /// Apple no está disponible o falló.
    case failed
}

/// Pedirle a la persona que confirme con Apple (una petición nueva de «Iniciar sesión con Apple»), justo antes de
/// borrar la cuenta. Lo implementa la pantalla con la hoja del sistema (`AppleIDConfirmation`, en las vistas); las
/// pruebas usan uno falso.
@MainActor
public protocol AppleReauthorizing {
    func confirm() async -> AppleReauthorization
}
