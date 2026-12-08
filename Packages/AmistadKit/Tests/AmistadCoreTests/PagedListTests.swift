import Foundation
import Testing
@testable import AmistadCore

@Suite("Listas por páginas: las cargas")
struct PagedListTests {
    private let all = Array(1...5)
    private func first(_ items: [Int]? = nil) -> Result<Page<Int>, any Error> {
        .success(Page(slicing: items ?? all, first: 2, after: nil))
    }

    @Test func aLoadCountsAsDoneOnlyWhenItArrived() {
        var list = PagedList<Int>()
        #expect(list.needsLoad)

        // Va en camino: al aparecer otra vez no se pide otra.
        let load = list.begin(resetting: false)
        #expect(!list.needsLoad)

        // Se cancela: no es un error, y como no llegó, se pide al volver.
        let again1 = list.end(load, with: .failure(CancellationError()))
        #expect(!again1)
        #expect(list.state == .loading)
        #expect(list.needsLoad)

        // Falla: el error, y también se pide al volver.
        let failing = list.begin(resetting: false)
        _ = list.end(failing, with: .failure(AppError(.offline)))
        #expect(list.state.error?.reason == .offline)
        #expect(list.needsLoad)

        // Llega: ya no se pide (tampoco vacía).
        let arriving = list.begin(resetting: false)
        _ = list.end(arriving, with: first())
        #expect(list.state.value?.items == [1, 2])
        #expect(!list.needsLoad)
        var empty = PagedList<Int>()
        _ = empty.end(empty.begin(resetting: false), with: first([]))
        #expect(empty.state == .empty)
        #expect(!empty.needsLoad)
    }

    @Test func urlSessionCancellationIsNotAnError() {
        var list = PagedList<Int>()
        let load = list.begin(resetting: false)
        _ = list.end(load, with: .failure(URLError(.cancelled)))
        #expect(list.state == .loading)
    }

    @Test func anotherQueryStopsShowingTheOldOneAndRefreshingKeepsIt() {
        var list = PagedList<Int>()
        _ = list.end(list.begin(resetting: false), with: first())

        let refresh = list.begin(resetting: false)
        #expect(list.state.value?.items == [1, 2], "Refrescar deja lo que había")
        _ = list.end(refresh, with: .failure(AppError(.offline)))
        #expect(list.state.value?.items == [1, 2], "Y si falla, se queda")

        let other = list.begin(resetting: true)
        #expect(list.state == .loading, "Otra consulta: lo de antes deja de verse")
        _ = list.end(other, with: .failure(AppError(.offline)))
        #expect(list.state.error?.reason == .offline)
    }

    @Test func anOldAnswerIsNotShownAndAsksAgainOnlyIfNothingElseWill() {
        // La nueva llegó: la vieja no la pisa ni pide nada.
        var list = PagedList<Int>()
        let old = list.begin(resetting: true)
        let new = list.begin(resetting: true)
        let again2 = list.end(new, with: first([9]))
        #expect(!again2)
        let again3 = list.end(old, with: first())
        #expect(!again3)
        #expect(list.state.value?.items == [9])

        // La nueva va en camino: ella contesta.
        var onItsWay = PagedList<Int>()
        let older = onItsWay.begin(resetting: true)
        let newer = onItsWay.begin(resetting: true)
        let again4 = onItsWay.end(older, with: first())
        #expect(!again4)
        #expect(onItsWay.state == .loading)
        _ = onItsWay.end(newer, with: first([9]))

        // La nueva se canceló: nadie más va a pedir, y la vieja dice que hay que pedir de nuevo.
        var cancelled = PagedList<Int>()
        let stale = cancelled.begin(resetting: true)
        let cancelledLoad = cancelled.begin(resetting: true)
        let again5 = cancelled.end(cancelledLoad, with: .failure(CancellationError()))
        #expect(!again5)
        let again6 = cancelled.end(stale, with: first())
        #expect(again6)
        #expect(cancelled.state == .loading)

        // Un error viejo tampoco pisa la lista nueva.
        var errors = PagedList<Int>()
        let oldError = errors.begin(resetting: true)
        let empty = errors.begin(resetting: true)
        _ = errors.end(empty, with: first([]))
        let again7 = errors.end(oldError, with: .failure(AppError(.offline)))
        #expect(!again7)
        #expect(errors.state == .empty)
    }

    @Test func theNextPageIsTiedToItsList() {
        var list = PagedList<Int>()
        _ = list.end(list.begin(resetting: false), with: first())

        let more = list.beginMore()
        #expect(more?.cursor == "2")
        #expect(list.beginMore() == nil, "La de esta lista ya va en camino")

        // Otra consulta: su página no espera a la vieja.
        let other = list.begin(resetting: true)
        _ = list.end(other, with: first([10, 11, 12]))
        let newMore = list.beginMore()
        #expect(newMore?.cursor == "2")

        // Llega la vieja: no se agrega a la nueva ni suelta la de la nueva.
        list.endMore(more!, with: .success(Page(slicing: all, first: 2, after: "2")))
        #expect(list.state.value?.items == [10, 11], "Con el mismo cursor, pero de otra lista")
        #expect(list.beginMore() == nil)

        list.endMore(newMore!, with: .success(Page(slicing: [10, 11, 12], first: 2, after: "2")))
        #expect(list.state.value?.items == [10, 11, 12])
        #expect(!list.hasMore)
    }

    @Test func aFailedPageSaysSoAndACancelledOneDoesNot() {
        var list = PagedList<Int>()
        _ = list.end(list.begin(resetting: false), with: first())

        let cancelled = list.beginMore()!
        list.endMore(cancelled, with: .failure(URLError(.cancelled)))
        #expect(!list.loadMoreFailed, "Salir con el indicador a la vista no es que falló")

        let failing = list.beginMore()!
        list.endMore(failing, with: .failure(AppError(.offline)))
        #expect(list.loadMoreFailed)

        // Reintentar quita el aviso; recargar también.
        let retry = list.beginMore()!
        #expect(!list.loadMoreFailed)
        list.endMore(retry, with: .failure(AppError(.offline)))
        #expect(list.loadMoreFailed)
        _ = list.begin(resetting: false)
        #expect(!list.loadMoreFailed)
    }

    @Test func anOldPageFailingDoesNotSayTheNewListFailed() {
        var list = PagedList<Int>()
        _ = list.end(list.begin(resetting: false), with: first())
        let old = list.beginMore()!
        _ = list.end(list.begin(resetting: true), with: first())
        list.endMore(old, with: .failure(AppError(.offline)))
        #expect(!list.loadMoreFailed)
    }

    @Test func resultCatchesWhatTheRequestThrows() async {
        @Sendable func fails() async throws -> Int { throw AppError(.offline) }
        @Sendable func answers() async throws -> Int { 7 }
        let failed = await Result { try await fails() }
        #expect((try? failed.get()) == nil)
        let succeeded = await Result { try await answers() }
        #expect((try? succeeded.get()) == 7)
    }
}
