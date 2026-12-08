import Foundation

/// Una lista por páginas y sus cargas: lo que se muestra (`state`) y la cuenta de qué va en camino. Lo usan las
/// listas con filtros o búsqueda (Mensajes, Series, Grupos), con las mismas reglas:
///
/// - Una carga cuenta como hecha solo cuando llegó. Una cancelada (la pantalla dejó de verse, otra consulta la
///   reemplazó) no es un error: no cambia lo que se ve y, como no llegó, al volver se pide de nuevo (`needsLoad`).
///   Mientras una va en camino no se pide otra.
/// - Cada carga lleva su número: la respuesta de una carga anterior no se muestra. Si esa respuesta vieja llega
///   cuando la más nueva ya se canceló, nadie más va a pedir y la lista se quedaría cargando: `end(_:with:)` dice
///   que hay que pedir de nuevo. Solo pasa por una respuesta descartada, así que no hay bucle.
/// - Otra consulta (`begin(resetting: true)`) deja de mostrar lo de antes: se ve cargando, y si falla, el error.
///   Refrescar (`begin(resetting: false)`) deja lo que había mientras llega lo nuevo.
/// - La página que sigue va atada a su lista: la de una lista anterior que siga en camino no detiene ni suelta la
///   de la nueva, y no se agrega a ella. Si no llega, `loadMoreFailed` («No se pudo cargar más · Reintentar»);
///   cancelarla no es que falló.
///
/// Es un valor: el view model lo guarda en una propiedad observada y lo cambia con estos pasos, antes y después de
/// cada petición (`await Result(awaiting:)` entre los dos).
public struct PagedList<Item> {
    public private(set) var state: ViewState<PagedItems<Item>> = .loading
    /// La página que seguía no llegó: el final de la lista dice «No se pudo cargar más · Reintentar».
    public private(set) var loadMoreFailed = false

    /// El número de la carga vigente: la respuesta de una anterior no se muestra.
    private var loads = 0
    /// Las cargas de la primera página que van en camino. Se lleva aparte del estado: una carga cancelada deja el
    /// estado como estaba (cargando) y no cuenta como hecha.
    private var running = 0
    /// La carga (su número) cuya página siguiente va en camino.
    private var loadingMoreFor: Int?

    public init() {}

    /// Una carga de la primera página, empezada con `begin(resetting:)`.
    public struct Load: Sendable {
        fileprivate let number: Int
    }

    /// Una petición de la página que sigue, empezada con `beginMore()`.
    public struct More: Sendable {
        fileprivate let number: Int
        /// El cursor con que se pide.
        public let cursor: String
    }

    /// Hay que pedir al aparecer: la lista no ha llegado (la carga no se hizo, se canceló o falló) y no va otra en
    /// camino. Una que llegó, con datos o vacía, no se vuelve a pedir: se queda donde iba.
    public var needsLoad: Bool {
        guard running == 0 else { return false }
        switch state {
        case .loaded, .empty:
            return false
        case .loading, .failed:
            return true
        }
    }

    /// Hay más que pedir al llegar al final.
    public var hasMore: Bool { state.value?.hasMore ?? false }

    /// Empieza a pedir la primera página.
    /// - Parameter resetting: otra consulta (otro filtro u otro texto): lo de antes deja de verse.
    public mutating func begin(resetting: Bool) -> Load {
        loads += 1
        running += 1
        loadMoreFailed = false
        if resetting {
            state = .loading
        } else {
            state.startLoading()
        }
        return Load(number: loads)
    }

    /// Llegó la primera página, o falló. Devuelve `true` si hay que pedirla de nuevo: la respuesta llegó tarde
    /// (hay una carga más nueva), ninguna otra va en camino y la lista sigue cargando, porque la más nueva se
    /// canceló. Quien pide no lo hace si su propia tarea ya se canceló.
    public mutating func end(_ load: Load, with result: Result<Page<Item>, any Error>) -> Bool {
        running -= 1
        guard load.number == loads else {
            return running == 0 && state.isLoading
        }
        switch result {
        case .success(let page):
            state.replace(with: page)
        case .failure(let error):
            // Cancelada: no es un error, y como no llegó, al volver se pide de nuevo.
            if !isCancellation(error) {
                state.fail(with: error)
            }
        }
        return false
    }

    /// Empieza a pedir la página que sigue: `nil` si no hay más, o si la de esta lista ya va en camino.
    public mutating func beginMore() -> More? {
        guard loadingMoreFor != loads, let cursor = state.value?.nextCursor else { return nil }
        loadingMoreFor = loads
        loadMoreFailed = false
        return More(number: loads, cursor: cursor)
    }

    /// Llegó la página que seguía, o falló. Si la lista ya es otra, no se toca.
    public mutating func endMore(_ more: More, with result: Result<Page<Item>, any Error>) {
        if loadingMoreFor == more.number {
            loadingMoreFor = nil
        }
        guard more.number == loads else { return }
        switch result {
        case .success(let page):
            state.append(page, after: more.cursor)
        case .failure(let error):
            // Salir con el indicador a la vista no es que falló.
            if !isCancellation(error) {
                loadMoreFailed = true
            }
        }
    }
}

extension PagedList: Sendable where Item: Sendable {}

public extension Result where Failure == any Error {
    /// Lo que devolvió una petición, o el error con que falló. Corre donde la llamen (en el view model, en el hilo
    /// principal).
    nonisolated(nonsending) init(awaiting body: () async throws -> Success) async {
        do {
            self = .success(try await body())
        } catch {
            self = .failure(error)
        }
    }
}
