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
/// - Lo que tarda cada petición se mide con ese mismo tipo de reloj (`mark()` al mandarla, o `took` medido por quien
///   la manda): un cambio de hora a media petición no se cuenta como lo que tardó.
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

    /// La marca del reloj que no salta, al mandar una petición: con ella, `noted(serverTime:sentAt:answeredAt:)` mide lo
    /// que tardó.
    public func mark() -> Duration {
        elapsed()
    }

    /// Llegó la hora del servidor (`serverTime`) en la respuesta a una petición que salió en `mark` (de `mark()`) y
    /// llegó a `answeredAt` (hora del teléfono tal cual).
    public func noted(serverTime: Date, sentAt mark: Duration, answeredAt: Date) {
        noted(serverTime: serverTime, took: elapsed() - mark, answeredAt: answeredAt)
    }

    /// Llegó la hora del servidor (`serverTime`) en la respuesta a una petición que tardó `took` (medido con un reloj
    /// que no salta) y llegó a `answeredAt` (hora del teléfono tal cual). El servidor la puso en algún momento mientras
    /// tanto: se mide contra el punto medio, así lo que tardó la respuesta no cuenta como diferencia; y contra la hora
    /// del teléfono al llegar, la que se ve ahora (si alguien la cambió a media petición, la de después). Se llama al
    /// recibir la respuesta.
    public func noted(serverTime: Date, took: Duration, answeredAt: Date) {
        let half = max(.zero, took) / 2
        skew = answeredAt.addingTimeInterval(-Self.seconds(half)).timeIntervalSince(serverTime)
        measured = (serverTime, elapsed() - half)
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
        return measured.serverTime.addingTimeInterval(Self.seconds(since))
    }

    static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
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
