import AmistadCore
import Foundation
import Observation

/// Mantenimiento y versión, para toda la app y en las dos apps: lo que la API dice antes de ejecutar.
///
/// Se entera por dos lados: el cliente de la API avisa cada respuesta (`observed`: el error de mantenimiento o de versión
/// obligatoria, con el mensaje del panel y la tienda, o que pasó las compuertas, con el orden en que salió su petición) y
/// la configuración (`received`: `maintenance`, `update` y `texts` de la operación propia `ServiceStatus`, que se pide
/// al abrir, al volver al frente, con «Reintentar», cada minuto mientras el mantenimiento está a la vista y al
/// destaparse, con el orden en que salió su petición).
///
/// **Una sola regla: manda lo más nuevo.** Cada respuesta y cada configuración tiene el orden en que salió su petición;
/// la configuración va justo después de la señal de su misma respuesta (lo que dice es más preciso que «pasó»). Tapa
/// lo más nuevo que dice mantenimiento o versión obligatoria; destapa lo más nuevo que pasó (una respuesta o una
/// configuración que ya no lo dice). Lo que salió antes que la última que pasó no tapa (llegó tarde), y lo que salió
/// antes que lo que tapó no destapa ni cambia lo que se ve.
///
/// - Con mantenimiento o versión obligatoria la app se tapa (`presentation`): mantenimiento con el mensaje del panel y
///   «Reintentar»; versión con su mensaje, la tienda (la del servidor, o la de la app si el servidor no la manda) y «Ya
///   actualicé». Lo que no se debe tapar lo dice quien llama (`keepsWorking`: en Servidores, todo lo que funciona sin
///   red): entonces se avisa arriba. En Amistad, «Ver mis boletos guardados» los presenta encima de la compuerta, que
///   sigue ahí al cerrarlos.
/// - Al destaparse se avisa (`reopened`: lo pendiente se sube y lo que se ve vuelve a cargar) y se vuelve a pedir la
///   configuración.
/// - Una versión recomendada (y no obligatoria) es un aviso que se puede cerrar («Ahora no»): vuelve pasados
///   `remindAfterDays` días (con 0, no vuelve para esa versión). No se ve mientras la app está tapada.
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

    /// Cada cuánto se vuelve a preguntar mientras el mantenimiento está a la vista.
    public static let maintenanceRecheck: Duration = .seconds(60)

    public private(set) var block: Block?
    /// Se está preguntando por el estado (al abrir, al volver al frente o con «Reintentar»).
    public private(set) var isChecking = false
    /// El aviso de privacidad y los términos de la última configuración que llegó (`texts`), si los mandó.
    public private(set) var texts: LegalTexts?
    /// Con la app tapada, hay boletos guardados de la cuenta con sesión: la pantalla ofrece verlos (Amistad).
    public private(set) var offersSavedTickets = false
    /// Se eligió «Ver mis boletos guardados»: se presentan encima de la compuerta, que no se quita.
    public private(set) var isShowingSavedTickets = false
    /// La configuración que se volvió a pedir al destaparse.
    public private(set) var reopenRefresh: Task<Void, Never>?

    private var storedRecommendation: Recommendation?
    /// Dónde va algo en el orden de «lo más nuevo»: la señal de la petición `n` en `(n, 0)` y su configuración justo
    /// después, en `(n, 1, k)`, con `k` el número de configuración que llegó (dos sin orden de petición no empatan).
    private struct Position: Comparable {
        var request: UInt64
        var isConfiguration: Int = 0
        var arrival: UInt64 = 0

        static func < (lhs: Position, rhs: Position) -> Bool {
            (lhs.request, lhs.isConfiguration, lhs.arrival) < (rhs.request, rhs.isConfiguration, rhs.arrival)
        }
    }

    /// Lo último que pasó y lo que tapó. `latest` es el orden de la petición más nueva que se vio.
    private var lastPassed = Position(request: 0)
    private var closedAt = Position(request: 0)
    private var latest: UInt64 = 0
    private var configurations: UInt64 = 0
    private let check: @MainActor () async throws -> ServiceStatus
    private let reminders: any UpdateReminders
    private let now: @MainActor () -> Date
    private let reopened: @MainActor () -> Void
    private let fallbackStoreURL: URL?
    private let appName: String
    private let savedTickets: @MainActor () async -> Bool
    private let wait: @Sendable (Duration) async throws -> Void
    private let maintenanceBanner: String
    private let updateBanner: String

    /// - Parameters:
    ///   - check: pide el estado a la API (`ServiceStatus`).
    ///   - reopened: la app se destapó (terminó el mantenimiento o ya se acepta la versión).
    ///   - fallbackStoreURL: la tienda de la app (`AMISTAD_STORE_URL`) para cuando el servidor no manda la suya.
    ///   - appName: el nombre de la app en la tienda, para decir dónde buscarla si no hay enlace.
    ///   - savedTickets: si hay boletos guardados de la cuenta con sesión (Amistad); con la app tapada se ofrecen.
    ///   - wait: la espera entre preguntas durante el mantenimiento; las pruebas la controlan.
    ///   - maintenanceBanner, updateBanner: lo que dice el aviso de arriba cuando no se tapa.
    public init(
        check: @escaping @MainActor () async throws -> ServiceStatus,
        reminders: any UpdateReminders,
        now: @escaping @MainActor () -> Date = { Date() },
        reopened: @escaping @MainActor () -> Void = {},
        fallbackStoreURL: URL? = nil,
        appName: String = "la app",
        savedTickets: @escaping @MainActor () async -> Bool = { false },
        wait: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        maintenanceBanner: String = "En mantenimiento: vuelve en unos minutos.",
        updateBanner: String = "Hay una versión nueva: actualiza la app."
    ) {
        self.check = check
        self.reminders = reminders
        self.now = now
        self.reopened = reopened
        self.fallbackStoreURL = fallbackStoreURL
        self.appName = appName
        self.savedTickets = savedTickets
        self.wait = wait
        self.maintenanceBanner = maintenanceBanner
        self.updateBanner = updateBanner
    }

    /// Cómo se muestra. Con `keepsWorking` (hay trabajo que no se debe tapar) se avisa arriba en vez de tapar.
    public func presentation(keepsWorking: Bool) -> Presentation {
        guard let block else { return .none }
        return keepsWorking ? .banner(block) : .cover(block)
    }

    /// El aviso de una versión recomendada, solo con la app destapada.
    public var recommendation: Recommendation? {
        block == nil ? storedRecommendation : nil
    }

    /// Lo que dice el aviso de arriba cuando no se tapa (sin enlace a la tienda, también dónde buscar la app).
    public func bannerText(_ block: Block) -> String {
        switch block {
        case .maintenance: maintenanceBanner
        case .updateRequired(_, let storeURL): storeURL == nil ? Sentences.join(updateBanner, storeHint) : updateBanner
        }
    }

    /// Sin enlace a la tienda: dónde buscar la app.
    public var storeHint: String {
        "Busca «\(appName)» en la App Store y actualízala."
    }

    /// Lo que el cliente de la API vio en una respuesta.
    public func observed(_ signal: GateSignal) {
        latest = max(latest, signal.sent)
        let position = Position(request: signal.sent)
        guard let error = signal.error else {
            passed(at: position, askAgain: true)
            return
        }
        switch error.reason {
        case .maintenance:
            close(.maintenance(message: error.message), at: position)
        case .updateRequired:
            close(.updateRequired(message: error.message, storeURL: error.storeURL ?? fallbackStoreURL), at: position)
        case .offline, .unauthenticated, .sessionUnverified, .failed:
            break
        }
    }

    /// Lo que dijo la configuración, en el orden de su petición (sin orden: justo después de lo más nuevo que se vio).
    public func received(_ status: ServiceStatus) {
        if let order = status.requestOrder { latest = max(latest, order) }
        configurations += 1
        let position = Position(request: status.requestOrder ?? latest, isConfiguration: 1, arrival: configurations)
        if let texts = status.texts { self.texts = texts }
        if status.maintenance.active {
            close(.maintenance(message: status.maintenance.message?.localized.nonEmpty ?? AppError(.maintenance).message), at: position)
        } else if let update = status.update, update.required {
            let message = update.message?.localized.nonEmpty ?? AppError(.updateRequired).message
            close(.updateRequired(message: message, storeURL: update.storeLink ?? fallbackStoreURL), at: position)
        } else {
            passed(at: position, askAgain: false)
        }
        storedRecommendation = recommendation(status).flatMap { remindsAgain($0, after: status.update?.remindAfterDays ?? 0) ? $0 : nil }
    }

    /// Pregunta el estado a la API: al abrir, al volver al frente y con «Reintentar» («Ya actualicé»). Una a la vez. Si
    /// no hay respuesta, todo se queda como estaba (lo que sí contestó ya lo avisó el cliente).
    public func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        if let status = try? await check() {
            received(status)
        }
    }

    /// Mientras el mantenimiento está a la vista (tapando o como aviso arriba): vuelve a preguntar cada
    /// `maintenanceRecheck`, hasta que termine o se cancele la tarea (la compuerta dejó de verse o cambió).
    public func keepChecking() async {
        while case .maintenance = block {
            do {
                try await wait(Self.maintenanceRecheck)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    /// Con la app tapada: revisa si hay boletos guardados que ofrecer.
    public func checkSavedTickets() async {
        guard block != nil else {
            offersSavedTickets = false
            return
        }
        let has = await savedTickets()
        offersSavedTickets = has && block != nil
    }

    /// «Ver mis boletos guardados»: se presentan encima de la compuerta, que sigue tapando lo demás.
    public func showSavedTickets() {
        guard block != nil, offersSavedTickets else { return }
        isShowingSavedTickets = true
    }

    /// Se cerraron los boletos guardados: la compuerta sigue ahí.
    public func closeSavedTickets() {
        isShowingSavedTickets = false
    }

    /// «Ahora no» en el aviso de versión recomendada.
    public func dismissRecommendation() {
        guard let recommendation = storedRecommendation else { return }
        reminders.dismiss(version: recommendation.version, at: now())
        storedRecommendation = nil
    }

    /// Tapa, si es lo más nuevo: no si salió antes que lo último que pasó (llegó tarde), ni si salió antes que lo que
    /// ya tapa (lo que se ve es lo más nuevo).
    private func close(_ block: Block, at position: Position) {
        guard position > lastPassed, position > closedAt else { return }
        self.block = block
        closedAt = position
    }

    /// Pasó: destapa si salió después de lo que tapó.
    private func passed(at position: Position, askAgain: Bool) {
        lastPassed = max(lastPassed, position)
        if block != nil, position > closedAt { open(askAgain: askAgain) }
    }

    private func open(askAgain: Bool) {
        block = nil
        offersSavedTickets = false
        isShowingSavedTickets = false
        reopened()
        // Lo que no se supo mientras estaba tapada (el aviso de versión recomendada).
        if askAgain {
            reopenRefresh = Task { await self.refresh() }
        }
    }

    private func recommendation(_ status: ServiceStatus) -> Recommendation? {
        guard !status.maintenance.active, let update = status.update, update.recommended, !update.required else { return nil }
        return Recommendation(
            version: update.recommendedVersion,
            message: update.message?.localized.nonEmpty ?? "Hay una versión nueva de la app. Actualízala cuando puedas.",
            storeURL: update.storeLink ?? fallbackStoreURL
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
