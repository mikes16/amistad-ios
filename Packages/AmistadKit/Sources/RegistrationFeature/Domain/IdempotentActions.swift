import AmistadCore
import Foundation

/// La llave de idempotencia de una acción que no debe hacerse dos veces: registrarse o cancelar.
///
/// - La llave se crea cuando la persona confirma.
/// - Si la llamada falla sin respuesta (sin conexión, la API no contestó, un error), la misma acción con
///   los mismos datos repite la llave: si la primera sí llegó, la API contesta lo mismo que entonces en lugar
///   de hacerlo otra vez.
/// - Una respuesta definitiva (lo hizo, o por qué no) gasta la llave: la siguiente acción lleva otra.
/// - Si los datos cambian (otras personas, otro total), también lleva otra: la API rechaza una llave
///   repetida con otros datos.
struct RetryKey<Action: Equatable> {
    private var pending: (action: Action, key: UUID)?
    private let makeKey: () -> UUID

    init(makeKey: @escaping () -> UUID) {
        self.makeKey = makeKey
    }

    /// La llave para mandar `action` ahora: la misma del intento anterior si fue esta acción y no tuvo
    /// respuesta; si no, una nueva.
    mutating func key(for action: Action) -> UUID {
        if let pending, pending.action == action {
            return pending.key
        }
        let key = makeKey()
        pending = (action, key)
        return key
    }

    /// Llegó la respuesta de `action`: su llave ya no se repite.
    mutating func answered(_ action: Action) {
        if pending?.action == action {
            pending = nil
        }
    }
}

/// Registrarse a un evento sin registrarse dos veces. Ver `RetryKey`.
@MainActor
public final class RegisterForEvent {
    private let repository: any RegistrationRepository
    private var keys: RetryKey<RegistrationRequest>

    /// - Parameter makeKey: cómo se crea cada llave; las pruebas pueden fijarlas.
    public init(repository: any RegistrationRepository, makeKey: @escaping () -> UUID = { UUID() }) {
        self.repository = repository
        keys = RetryKey(makeKey: makeKey)
    }

    public func callAsFunction(_ request: RegistrationRequest) async throws -> RegistrationOutcome {
        let key = keys.key(for: request)
        let outcome = try await repository.register(request, idempotencyKey: key)
        keys.answered(request)
        return outcome
    }
}

/// Cancelar un registro sin cancelarlo dos veces. Ver `RetryKey`.
@MainActor
public final class CancelRegistration {
    private let repository: any MyRegistrationsRepository
    private var keys: RetryKey<MyRegistration.ID>

    /// - Parameter makeKey: cómo se crea cada llave; las pruebas pueden fijarlas.
    public init(repository: any MyRegistrationsRepository, makeKey: @escaping () -> UUID = { UUID() }) {
        self.repository = repository
        keys = RetryKey(makeKey: makeKey)
    }

    public func callAsFunction(_ id: MyRegistration.ID) async throws -> CancellationOutcome {
        let key = keys.key(for: id)
        let outcome = try await repository.cancel(id, idempotencyKey: key)
        keys.answered(id)
        return outcome
    }
}

/// Pagar con tarjeta lo que falta de un registro sin abrir dos pagos. Ver `RetryKey`: el mismo registro con el
/// mismo saldo esperado repite la llave tras un fallo sin respuesta; otro saldo lleva otra.
@MainActor
public final class PayRegistration {
    private let repository: any MyRegistrationsRepository
    private var keys: RetryKey<PayRequest>

    /// - Parameter makeKey: cómo se crea cada llave; las pruebas pueden fijarlas.
    public init(repository: any MyRegistrationsRepository, makeKey: @escaping () -> UUID = { UUID() }) {
        self.repository = repository
        keys = RetryKey(makeKey: makeKey)
    }

    public func callAsFunction(_ request: PayRequest) async throws -> PayOutcome {
        let key = keys.key(for: request)
        let outcome = try await repository.pay(request, idempotencyKey: key)
        keys.answered(request)
        return outcome
    }
}
