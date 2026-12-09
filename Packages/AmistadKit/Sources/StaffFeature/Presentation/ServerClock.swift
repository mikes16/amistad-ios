import AmistadCore
import Foundation
import Observation

/// Qué tan adelantado o atrasado va el reloj del teléfono, contra la hora del servidor que llega en `staffMe` y en la
/// respuesta de cada lote de entradas (`serverTime`). No corrige la hora que se manda: solo la mide y avisa.
///
/// - Si la diferencia pasa de 2 minutos, «Hoy» y el escáner lo dicen (`notice`): la API usa la hora del teléfono para
///   las entradas (y la suya si la del teléfono está fuera de rango).
/// - Con una medida reciente da la hora del servidor (`serverNow`), contada con un reloj que no se mueve aunque alguien
///   cambie la hora del teléfono (`ContinuousClock`): así el plazo de 30 días de «lo pendiente de otra cuenta» no se
///   acerca adelantando el reloj. Sin medida reciente (por ejemplo, recién abierta la app sin red), no hay.
@MainActor
@Observable
public final class ServerClock {
    /// Desde cuánta diferencia se avisa.
    public static let tolerance: TimeInterval = 2 * 60
    /// Cuánto tiempo sirve una medida para dar la hora del servidor.
    public static let recent: Duration = .seconds(12 * 60 * 60)

    /// La hora del teléfono menos la del servidor, en la última medida: positiva si el teléfono va adelantado.
    public private(set) var skew: TimeInterval?
    @ObservationIgnored private var measured: (serverTime: Date, at: Duration)?
    @ObservationIgnored private let elapsed: () -> Duration

    /// - Parameter elapsed: tiempo transcurrido de un reloj que no cambia con la hora del teléfono; las pruebas lo
    ///   controlan.
    public init(elapsed: (() -> Duration)? = nil) {
        if let elapsed {
            self.elapsed = elapsed
        } else {
            let start = ContinuousClock.now
            self.elapsed = { ContinuousClock.now - start }
        }
    }

    /// Llegó la hora del servidor (`serverTime`) en la respuesta a una petición que salió a `requestedAt` y llegó a
    /// `answeredAt` (horas del teléfono tal cual). El servidor la puso en algún momento entre las dos: se mide contra el
    /// punto medio, así lo que tardó la respuesta no cuenta como diferencia. Se llama al recibir la respuesta.
    public func noted(serverTime: Date, requestedAt: Date, answeredAt: Date) {
        let latency = max(0, answeredAt.timeIntervalSince(requestedAt))
        skew = requestedAt.addingTimeInterval(latency / 2).timeIntervalSince(serverTime)
        measured = (serverTime, elapsed() - .seconds(latency / 2))
    }

    /// «El reloj de este teléfono va 5 min atrasado: ajústalo.», si la diferencia pasa de 2 minutos.
    public var notice: String? {
        guard let skew, abs(skew) > Self.tolerance else { return nil }
        let direction = skew > 0 ? "adelantado" : "atrasado"
        return "El reloj de este teléfono va \(Self.amount(abs(skew))) \(direction): ajústalo."
    }

    /// La hora del servidor ahora, si hay una medida reciente; `nil` si no.
    public func serverNow() -> Date? {
        guard let measured else { return nil }
        let since = elapsed() - measured.at
        guard since >= .zero, since <= Self.recent else { return nil }
        let seconds = Double(since.components.seconds) + Double(since.components.attoseconds) / 1e18
        return measured.serverTime.addingTimeInterval(seconds)
    }

    /// «5 min», «3 h», «31 días».
    static func amount(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 120 { return "\(minutes) min" }
        let hours = Int((seconds / 3600).rounded())
        if hours < 48 { return "\(hours) h" }
        let days = Int((seconds / 86_400).rounded())
        return days == 1 ? "1 día" : "\(days) días"
    }
}
