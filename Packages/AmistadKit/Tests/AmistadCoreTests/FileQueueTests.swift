import AmistadCore
import Foundation
import Testing

@Suite("La cola de los archivos")
struct FileQueueTests {
    /// Los almacenes cuentan con que su cola va en orden (su estado solo se toca dentro): dos trabajos de la misma
    /// cola nunca se enciman.
    ///
    /// Sin márgenes de tiempo que dependan de la máquina: el segundo se pide cuando el primero avisó que ya está dentro
    /// (antes era una espera de 50 ms, que en una máquina cargada no alcanzaba). Lo único con tiempo es cuánto espera el
    /// primero al segundo: si la cola los encimara, el segundo llegaría antes; en una máquina lenta, a lo más la prueba
    /// no lo vería, pero nunca falla sin motivo.
    @Test func twoJobsOfTheSameQueueNeverOverlap() async {
        let queue = FileQueue(label: "pruebas.cola")
        let started = DispatchSemaphore(value: 0)
        let second = DispatchSemaphore(value: 0)
        async let first: Bool = queue.run {
            started.signal()
            // Si el segundo corriera a la vez, avisaría aquí antes de que se acabe el tiempo.
            return second.wait(timeout: .now() + .milliseconds(300)) == .success
        }
        // Que el primero ya esté dentro antes de pedir el segundo.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                started.wait()
                continuation.resume()
            }
        }
        await queue.run { second.signal() }
        #expect(await first == false, "El segundo esperó a que terminara el primero")
    }

    @Test func itReturnsWhatTheWorkReturns() async {
        let queue = FileQueue(label: "pruebas.valor")
        #expect(await queue.run { 21 * 2 } == 42)
    }
}
