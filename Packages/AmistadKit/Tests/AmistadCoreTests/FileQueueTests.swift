import AmistadCore
import Foundation
import Testing

@Suite("La cola de los archivos")
struct FileQueueTests {
    /// Los almacenes cuentan con que su cola va en orden (su estado solo se toca dentro): dos trabajos de la misma
    /// cola nunca se enciman.
    @Test func twoJobsOfTheSameQueueNeverOverlap() async {
        let queue = FileQueue(label: "pruebas.cola")
        let second = DispatchSemaphore(value: 0)
        async let first: Bool = queue.run {
            // Si el segundo corriera a la vez, avisaría aquí antes de que se acabe el tiempo.
            second.wait(timeout: .now() + .milliseconds(300)) == .success
        }
        // Que el primero ya esté dentro antes de pedir el segundo.
        try? await Task.sleep(for: .milliseconds(50))
        await queue.run { second.signal() }
        #expect(await first == false, "El segundo esperó a que terminara el primero")
    }

    @Test func itReturnsWhatTheWorkReturns() async {
        let queue = FileQueue(label: "pruebas.valor")
        #expect(await queue.run { 21 * 2 } == 42)
    }
}
