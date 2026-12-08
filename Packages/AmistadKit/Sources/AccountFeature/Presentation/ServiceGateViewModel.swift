import AmistadCore
import Foundation
import Observation

/// Mantenimiento y versión, para toda la app y en las dos apps: lo que la API dice antes de ejecutar.
///
/// Se entera por dos lados: el cliente de la API avisa cada respuesta (`observed`: el error de mantenimiento o de versión
/// obligatoria, con el mensaje del panel y la tienda, o que una respuesta pasó las compuertas) y la configuración
/// (`received`: `maintenance` y `update`, que trae Inicio y la operación propia `ServiceStatus`, que se pide al abrir, al
/// volver al frente y con «Reintentar»).
///
/// - Con mantenimiento o versión obligatoria, la app se tapa (`presentation`): mantenimiento con el mensaje del panel y
///   «Reintentar»; versión con su mensaje y el botón a la tienda. Lo que no se debe tapar (en Servidores, el escáner con
///   el turno abierto y la cola de entradas) lo dice quien llama (`keepsWorking`): entonces se avisa arriba.
/// - Se destapa cuando una respuesta pasa las compuertas o la configuración ya no lo dice. Una versión obligatoria que
///   dijo la configuración solo la quita otra configuración. Al destaparse se avisa (`reopened`): lo pendiente se sube.
/// - Una versión recomendada (y no obligatoria) es un aviso que se puede cerrar («Ahora no»): vuelve pasados
///   `remindAfterDays` días (con 0, no vuelve para esa versión).
@MainActor
@Observable
public final class ServiceGateViewModel {
    /// Lo que tapa la app.
    public enum Block: Hashable, Sendable {
        case maintenance(message: String)
        case updateRequired(message: String, storeURL: URL?)
    }

    /// Cómo se muestra ahora.
    public enum Presentation: Hashable, Sendable {
        case none
        /// Tapa todo.
        case cover(Block)
        /// Un aviso arriba: hay trabajo que no se debe tapar.
        case banner(Block)
    }

    /// El aviso de una versión recomendada.
    public struct Recommendation: Hashable, Sendable {
        public let version: String
        public let message: String
        public let storeURL: URL?
    }

    public private(set) var block: Block?
    public private(set) var recommendation: Recommendation?
    /// Se está preguntando por el estado (al abrir, al volver al frente o con «Reintentar»).
    public private(set) var isChecking = false
    /// El aviso de privacidad y los términos de la última configuración que llegó (`texts`), si los mandó.
    public private(set) var texts: LegalTexts?

    /// La versión obligatoria la dijo la configuración: una respuesta que pasa no la quita (la API no la revisa en
    /// cada llamada si su lectura falla), solo otra configuración.
    private var blockedByConfig = false
    private let check: @MainActor () async throws -> ServiceStatus
    private let reminders: any UpdateReminders
    private let now: @MainActor () -> Date
    private let reopened: @MainActor () -> Void

    /// - Parameters:
    ///   - check: pide el estado a la API (`ServiceStatus`).
    ///   - reopened: la app se destapó (terminó el mantenimiento o ya se acepta la versión).
    public init(
        check: @escaping @MainActor () async throws -> ServiceStatus,
        reminders: any UpdateReminders,
        now: @escaping @MainActor () -> Date = { Date() },
        reopened: @escaping @MainActor () -> Void = {}
    ) {
        self.check = check
        self.reminders = reminders
        self.now = now
        self.reopened = reopened
    }

    /// Cómo se muestra. Con `keepsWorking` (hay trabajo a la vista que no se debe tapar) se avisa arriba en vez de tapar.
    public func presentation(keepsWorking: Bool) -> Presentation {
        guard let block else { return .none }
        return keepsWorking ? .banner(block) : .cover(block)
    }

    /// Lo que el cliente de la API vio en una respuesta: el error de las compuertas o `nil` si pasó.
    public func observed(_ error: AppError?) {
        guard let error else {
            if block != nil, !blockedByConfig { open() }
            return
        }
        switch error.reason {
        case .maintenance:
            close(.maintenance(message: error.message), byConfig: false)
        case .updateRequired:
            close(.updateRequired(message: error.message, storeURL: error.storeURL), byConfig: false)
        case .offline, .unauthenticated, .sessionUnverified, .failed:
            break
        }
    }

    /// Lo que dijo la configuración.
    public func received(_ status: ServiceStatus) {
        if let texts = status.texts { self.texts = texts }
        if status.maintenance.active {
            close(.maintenance(message: status.maintenance.message?.localized.nonEmpty ?? AppError(.maintenance).message), byConfig: true)
        } else if let update = status.update, update.required {
            let message = update.message?.localized.nonEmpty ?? AppError(.updateRequired).message
            close(.updateRequired(message: message, storeURL: update.storeLink), byConfig: true)
        } else if block != nil {
            open()
        }
        recommendation = Self.recommendation(status).flatMap { remindsAgain($0, after: status.update?.remindAfterDays ?? 0) ? $0 : nil }
    }

    /// Pregunta el estado a la API: al abrir, al volver al frente y con «Reintentar». Una a la vez. Si no hay respuesta,
    /// todo se queda como estaba (lo que sí contestó ya lo avisó el cliente).
    public func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        if let status = try? await check() {
            received(status)
        }
    }

    /// «Ahora no» en el aviso de versión recomendada.
    public func dismissRecommendation() {
        guard let recommendation else { return }
        reminders.dismiss(version: recommendation.version, at: now())
        self.recommendation = nil
    }

    private func close(_ block: Block, byConfig: Bool) {
        self.block = block
        blockedByConfig = byConfig
        if case .maintenance = block { recommendation = nil }
    }

    private func open() {
        block = nil
        blockedByConfig = false
        reopened()
    }

    private static func recommendation(_ status: ServiceStatus) -> Recommendation? {
        guard !status.maintenance.active, let update = status.update, update.recommended, !update.required else { return nil }
        return Recommendation(
            version: update.recommendedVersion,
            message: update.message?.localized.nonEmpty ?? "Hay una versión nueva de la app. Actualízala cuando puedas.",
            storeURL: update.storeLink
        )
    }

    /// Si el aviso vuelve: nunca se pospuso esa versión, o ya pasaron los días (con 0 días, no vuelve).
    private func remindsAgain(_ recommendation: Recommendation, after days: Int) -> Bool {
        guard let dismissed = reminders.dismissedAt(version: recommendation.version) else { return true }
        guard days > 0 else { return false }
        return now() >= dismissed.addingTimeInterval(TimeInterval(days) * 86_400)
    }
}

private extension String {
    var nonEmpty: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
