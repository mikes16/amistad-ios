import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import GroupsFeature

/// El directorio, con cada petición como la prueba la programe: de inmediato, lenta (y si la cancelan, falla como
/// la real: `URLSession` lanza `URLError.cancelled` y el cliente lo envuelve como `APIError.transport`), detenida
/// hasta que la prueba la suelte (`held`), o fallida. Páginas de 2.
private actor Directory: GroupsRepository {
    enum Plan {
        case now, slow, held, fail(AppError)
    }

    let held = Gate<Void>()
    private(set) var firstPages = 0
    private(set) var nextPages = 0
    private var firstPlan: [Plan]
    private var nextPlan: [Plan]
    let all: [GroupSummary]

    init(_ all: [GroupSummary], first: [Plan] = [], next: [Plan] = []) {
        self.all = all
        firstPlan = first
        nextPlan = next
    }

    func plan(first: [Plan] = [], next: [Plan] = []) {
        firstPlan = first
        nextPlan = next
    }

    func groups(after cursor: String?, filter: GroupFilter) async throws -> Page<GroupSummary> {
        let step: Plan
        if cursor == nil {
            firstPages += 1
            step = firstPlan.isEmpty ? .now : firstPlan.removeFirst()
        } else {
            nextPages += 1
            step = nextPlan.isEmpty ? .now : nextPlan.removeFirst()
        }
        switch step {
        case .now:
            break
        case .slow:
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                throw APIError.transport(URLError(.cancelled))
            }
        case .held:
            try await held.wait()
        case .fail(let error):
            throw error
        }
        let found = all.filter { group in filter.type.map { group.type == $0 } ?? true }
        return Page(slicing: found, first: 2, after: cursor)
    }

    func group(id: GroupSummary.ID) async throws -> GroupDetail { throw AppError(.failed) }
    func requestToJoin(groupId: GroupSummary.ID, name: String?, phone: String?) async throws -> String { throw AppError(.failed) }
}

/// Espera (con tope) a que se cumpla algo que pasa en otra tarea; si no, la prueba falla.
@MainActor
private func eventually(_ what: Comment, _ condition: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await condition()) {
        if ContinuousClock.now > deadline {
            Issue.record("No pasó: \(what)", sourceLocation: sourceLocation)
            return
        }
        await Task.yield()
    }
}

/// Le da tiempo a otra tarea de hacer lo que haría (para comprobar que no lo hizo).
private func settle() async {
    for _ in 0 ..< 200 { await Task.yield() }
}

@MainActor
@Suite("Grupos: las cargas")
struct GroupsLoadingTests {
    private let all = [
        group("g_1", "Uno", type: .smallGroup),
        group("g_2", "Dos", type: .smallGroup),
        group("g_3", "Tres", type: .smallGroup),
        group("g_4", "Cuatro", type: .ministry),
        group("g_5", "Cinco", type: .ministry),
        group("g_6", "Seis", type: .ministry),
    ]

    @Test func aFirstLoadCancelledByLeavingIsAskedAgainOnReturn() async {
        let repository = Directory(all, first: [.slow])
        let model = GroupsViewModel(repository: repository)
        let first = Task { await model.loadIfNeeded() }
        await eventually("se pide la primera página") { await repository.firstPages == 1 }

        // Mientras va en camino, aparecer otra vez no pide otra.
        let again = Task { await model.loadIfNeeded() }
        await settle()
        #expect(await repository.firstPages == 1)
        again.cancel()
        await again.value

        // Se deja la pestaña antes de que llegue: SwiftUI cancela la tarea.
        first.cancel()
        await first.value
        #expect(model.state == .loading, "Cancelar no es un error")

        await model.loadIfNeeded()
        #expect(model.rows.map(\.id) == ["g_1", "g_2"], "Al volver se pide de nuevo")
    }

    @Test func aFailedFirstLoadSaysSoAndIsAskedAgainOnReturn() async {
        let repository = Directory(all, first: [.fail(AppError(.offline))])
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()
        #expect(model.state.error?.reason == .offline)
        await model.loadIfNeeded()
        #expect(model.rows.map(\.id) == ["g_1", "g_2"])
    }

    @Test func comingBackFromAGroupDoesNotReloadNorLoseThePlace() async {
        let repository = Directory(all)
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()
        await model.loadMore()
        await model.loadIfNeeded()
        #expect(model.rows.count == 4)
        #expect(await repository.firstPages == 1)

        // Una lista que llegó vacía también llegó.
        let empty = Directory([])
        let nothing = GroupsViewModel(repository: empty)
        await nothing.loadIfNeeded()
        await nothing.loadIfNeeded()
        #expect(nothing.state == .empty)
        #expect(await empty.firstPages == 1)
    }

    @Test func aCancelledRefreshKeepsWhatIsOnScreen() async {
        let repository = Directory(all)
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()
        await repository.plan(first: [.slow])
        let refresh = Task { await model.load() }
        await eventually("se refresca") { await repository.firstPages == 2 }
        #expect(model.rows.map(\.id) == ["g_1", "g_2"], "Mientras llega lo nuevo, se queda lo que había")
        refresh.cancel()
        await refresh.value
        #expect(model.rows.map(\.id) == ["g_1", "g_2"])
        #expect(model.state.error == nil)
    }

    @Test func changingTheFilterMidLoadDoesNotShowTheOldListAsTheNewOne() async {
        let repository = Directory(all, first: [.now, .held])
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()

        // Cambia la zona: mientras llega, se ve cargando, no los grupos de antes.
        await repository.plan(first: [.held, .held])
        let zone = Task { await model.select(zone: "Norte") }
        await repository.held.requested()
        #expect(model.state == .loading)
        await repository.held.answer(())
        await zone.value

        // Cambia el tipo: igual.
        let selecting = Task { await model.select(type: .ministry) }
        await repository.held.requested()
        #expect(model.state == .loading)

        // Y la respuesta de antes, si llega después, no se muestra como la nueva.
        await repository.plan(first: [.held])
        let back = Task { await model.select(type: nil) }
        await repository.held.requested(2)
        await repository.held.answerNewest(())
        await back.value
        #expect(model.rows.map(\.id) == ["g_1", "g_2"])
        await repository.held.answer(())
        await selecting.value
        #expect(model.rows.map(\.id) == ["g_1", "g_2"], "La de ministerios llegó tarde: no se muestra")
        #expect(model.filter.type == nil)
    }

    @Test func anOldLoadArrivingAfterTheNewOneWasCancelledAsksAgain() async {
        let repository = Directory(all, first: [.held, .slow])
        let model = GroupsViewModel(repository: repository)
        // Va una carga suelta (un tipo); se jala para refrescar y se sale de la pestaña.
        let selecting = Task { await model.select(type: .ministry) }
        await repository.held.requested()
        let refreshing = Task { await model.load() }
        await eventually("se pide el refresco") { await repository.firstPages == 2 }
        refreshing.cancel()
        await refreshing.value

        // Al volver hay una en camino: no se pide otra.
        await model.loadIfNeeded()
        #expect(await repository.firstPages == 2)

        // La que iba en camino llega tarde y se descarta, pero no se queda cargando: se pide de nuevo.
        await repository.held.answer(())
        await selecting.value
        #expect(model.rows.map(\.id) == ["g_4", "g_5"])
        #expect(await repository.firstPages == 3)
    }

    @Test func whenBothLoadsWereCancelledNothingIsAskedUntilReturn() async {
        let repository = Directory(all, first: [.held, .slow])
        let model = GroupsViewModel(repository: repository)
        let selecting = Task { await model.select(type: .ministry) }
        await repository.held.requested()
        let refreshing = Task { await model.load() }
        await eventually("se pide el refresco") { await repository.firstPages == 2 }
        refreshing.cancel()
        await refreshing.value
        // Se dejó la pestaña: también la tarea de la primera se canceló.
        selecting.cancel()
        await repository.held.answer(())
        await selecting.value
        #expect(await repository.firstPages == 2, "Desde una tarea cancelada no se pide")

        await model.loadIfNeeded()
        #expect(model.rows.map(\.id) == ["g_4", "g_5"])
    }

    @Test func theOldListsNextPageDoesNotHoldNorJoinTheNewOne() async {
        let repository = Directory(all, next: [.held])
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()
        let old = Task { await model.loadMore() }
        await repository.held.requested()

        await model.select(type: .ministry)
        await model.loadMore()
        #expect(model.rows.map(\.id) == ["g_4", "g_5", "g_6"], "La página de la lista nueva se pide aunque la vieja vaya en camino")

        await repository.held.answer(())
        await old.value
        #expect(model.rows.map(\.id) == ["g_4", "g_5", "g_6"], "La vieja no se agrega a la nueva")
        #expect(!model.loadMoreFailed)
    }

    @Test func aFailedPageSaysSoACancelledOneDoesNotAndRetryingWorks() async {
        let repository = Directory(all, next: [.slow, .fail(AppError(.offline))])
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()

        let more = Task { await model.loadMore() }
        await eventually("se pide la página que sigue") { await repository.nextPages == 1 }
        more.cancel()
        await more.value
        #expect(!model.loadMoreFailed, "Salir con el indicador a la vista no es que falló")

        await model.loadMore()
        #expect(model.loadMoreFailed, "«No se pudo cargar más · Reintentar»")
        await model.loadMore()
        #expect(!model.loadMoreFailed)
        #expect(model.rows.map(\.id) == ["g_1", "g_2", "g_3", "g_4"])

        // Recargar también quita el aviso.
        await repository.plan(next: [.fail(AppError(.offline))])
        await model.loadMore()
        #expect(model.loadMoreFailed)
        await model.load()
        #expect(!model.loadMoreFailed)
    }
}
