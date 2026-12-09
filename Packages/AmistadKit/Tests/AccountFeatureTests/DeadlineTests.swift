import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

@Suite("Cuenta: el tope de espera")
struct DeadlineTests {
    @Test func inTimeTheOperationAnswers() async {
        // Un tope muy largo: la operación contesta de inmediato y gana sin depender de qué tan cargada esté la máquina
        // (con 5 s, en un simulador saturado el tope podía llegar antes de que la operación empezara).
        let value = await withDeadline(.seconds(3600), fallback: "tope") {
            Task.isCancelled ? "cancelada" : "operación"
        }
        #expect(value == "operación")
    }

    /// Si gana la operación, el tope se suelta (se cancela su espera): no queda una tarea esperando por cada llamada.
    @Test func whenTheOperationWinsTheDeadlineIsReleased() async {
        let (observed, report) = AsyncStream.makeStream(of: Bool.self)
        let value = await withDeadline(.seconds(3600), fallback: "tope", sleep: { _ in
            // Espera hasta que la cancelen, con tope propio para que la prueba falle en lugar de colgarse.
            try? await Task.sleep(for: .seconds(30))
            report.yield(Task.isCancelled)
        }) {
            "operación"
        }
        #expect(value == "operación")
        var reports = observed.makeAsyncIterator()
        #expect(await reports.next() == true, "El tope se canceló")
    }

    /// Pasado el tope sigue con lo de respaldo y cancela la operación: si sigue después, lo sabe.
    @Test func pastTheDeadlineTheOperationIsCancelled() async {
        let release = Gate<Void>()
        let (observed, report) = AsyncStream.makeStream(of: Bool.self)

        let value = await withDeadline(.milliseconds(20), fallback: "tope") {
            try? await release.wait()
            report.yield(Task.isCancelled)
            return "operación"
        }
        #expect(value == "tope")

        await release.requested()
        await release.answer(())
        var reports = observed.makeAsyncIterator()
        #expect(await reports.next() == true)
    }
}
