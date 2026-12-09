import AmistadTestSupport
import Foundation
import Testing

/// La compuerta de las pruebas (`AmistadTestSupport`): sin red, sin ciclos de espera y con tope.
@Suite("Pruebas: la compuerta")
struct GateTests {
    @Test func requestedWakesUpWhenTheRequestArrivesWhateverThePriority() async throws {
        // La tarea que llega a `wait()` tiene menos prioridad que la prueba que espera: igual entra (`requested()` se
        // suspende y no ocupa el actor).
        //
        // `.low` y no `.background`: en el simulador el sistema estrangula `.background`, y con unas 1 400 pruebas en
        // paralelo la tarea tardó 37 s en llegar a `wait()` (corrida 48181701562 del CI): la espera de 30 s venció sin
        // que nada se perdiera. Lo que se prueba es la diferencia de prioridad (`.low` contra `.high`), no cuánto tarda
        // el planificador en atender una tarea de fondo bajo carga.
        for _ in 0 ..< 50 {
            let gate = Gate<Int>()
            let waiting = Task(priority: .low) {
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
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("se esperaban 1 sin contestar y había 0; llegaron 0") }
        }
        // Una petición que llega tarde ya no espera: falla de inmediato, y dice cuánto tardó.
        await withKnownIssue {
            await #expect(throws: Gate<Int>.Expired.self) { try await gate.wait() }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("La petición llegó tarde") && $0.rawValue.contains("GateTests.swift") }
        }
    }

    @Test func aTimeoutSaysWhatDidArrive() async throws {
        let gate = Gate<Int>()
        let first = Task { try await gate.wait() }
        await gate.requested()
        await gate.answer(1)
        _ = try await first.value
        let second = Task { try? await gate.wait() }
        await gate.requested()
        await withKnownIssue {
            await gate.requested(2, within: .milliseconds(50))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("se esperaban 2 sin contestar y había 1; llegaron 2") && $0.rawValue.contains("se contestaron 1") }
        }
        await gate.answer(2)
        _ = await second.value
    }
}
