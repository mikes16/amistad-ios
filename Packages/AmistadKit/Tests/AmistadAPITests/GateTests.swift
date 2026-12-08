import AmistadTestSupport
import Foundation
import Testing

/// La compuerta de las pruebas (`AmistadTestSupport`): sin red, sin ciclos de espera y con tope.
@Suite("Pruebas: la compuerta")
struct GateTests {
    @Test func requestedWakesUpWhenTheRequestArrivesWhateverThePriority() async throws {
        // La tarea que llega a `wait()` tiene menos prioridad que la prueba que espera: igual entra.
        for _ in 0 ..< 50 {
            let gate = Gate<Int>()
            let waiting = Task(priority: .background) {
                for _ in 0 ..< 20 { await Task.yield() }
                return try await gate.wait()
            }
            await Task(priority: .high) { await gate.requested() }.value
            await gate.answer(7)
            #expect(try await waiting.value == 7)
        }
    }

    @Test func requestedCountsTheRequestsThatAreStillOpen() async throws {
        let gate = Gate<Int>()
        let first = Task { try await gate.wait() }
        let second = Task { try await gate.wait() }
        await gate.requested(2)
        await gate.answerNewest(2)
        await gate.answer(1)
        #expect(try await first.value + second.value == 3)

        // Ya estaban: no se espera.
        let third = Task { try await gate.wait() }
        await gate.requested()
        await gate.requested()
        await gate.fail(URLError(.notConnectedToInternet))
        await #expect(throws: URLError.self) { try await third.value }
    }

    @Test func aRequestThatNeverArrivesFailsTheTestAndTheGateCloses() async {
        let gate = Gate<Int>()
        await withKnownIssue {
            await gate.requested(within: .milliseconds(50))
        }
        // Una petición que llega tarde ya no espera: falla de inmediato.
        await #expect(throws: Gate<Int>.Expired.self) { try await gate.wait() }
    }
}
