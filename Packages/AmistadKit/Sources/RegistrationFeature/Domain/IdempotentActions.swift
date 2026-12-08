import AmistadCore
import Foundation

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
