import Foundation

/// Lo que muestra una pantalla: cargando, con datos, vacía o con error. Uno solo por pantalla.
public enum ViewState<Value> {
    case loading
    case loaded(Value)
    case empty
    case failed(AppError)
}

extension ViewState: Equatable where Value: Equatable {}
extension ViewState: Sendable where Value: Sendable {}

public extension ViewState {
    /// Los datos, si ya llegaron.
    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }

    /// El error, si la carga falló.
    var error: AppError? {
        if case .failed(let error) = self { return error }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    /// Una carga falló. Si ya había algo en pantalla se queda; el error solo se muestra con la pantalla vacía.
    mutating func fail(with error: any Error) {
        if value == nil {
            self = .failed(AppError(error))
        }
    }
}

// MARK: - Listas por páginas

// Las mismas reglas en todas las listas:
// - la primera página reemplaza lo que había; si viene sin nada, la lista queda vacía;
// - la página que sigue se agrega al final, solo si la lista sigue donde estaba cuando se pidió.
public extension ViewState {
    /// Llegó la primera página.
    mutating func replace<Item>(with page: Page<Item>) where Value == PagedItems<Item> {
        self = page.nodes.isEmpty ? .empty : .loaded(PagedItems(page))
    }

    /// Llegó la página que se pidió con `cursor`.
    mutating func append<Item>(_ page: Page<Item>, after cursor: String) where Value == PagedItems<Item> {
        guard case .loaded(var list) = self, list.nextCursor == cursor else { return }
        list.append(page)
        self = .loaded(list)
    }
}
