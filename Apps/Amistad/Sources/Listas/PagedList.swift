import AmistadAPI
import SwiftUI

/// Una lista que se pide por páginas: `first` + `after`.
@MainActor
final class PagedList<Item: Identifiable & Decodable & Sendable>: ObservableObject {
    @Published private(set) var items: [Item] = []
    @Published private(set) var hasMore = false
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var cursor: String?

    /// Pide la primera página y reemplaza lo que había.
    func reload(_ fetch: (String?) async throws -> Page<Item>) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await fetch(nil)
            items = page.nodes
            cursor = page.pageInfo.endCursor
            hasMore = page.pageInfo.hasNextPage
            errorMessage = nil
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// Pide la página que sigue y la agrega.
    func loadMore(_ fetch: (String?) async throws -> Page<Item>) async {
        guard hasMore, !isLoading, let cursor else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await fetch(cursor)
            items.append(contentsOf: page.nodes)
            self.cursor = page.pageInfo.endCursor
            hasMore = page.pageInfo.hasNextPage
        } catch {
            // Se queda con lo que ya tenía; al volver a llegar al final lo intenta de nuevo.
        }
    }
}

/// Lo que se ve mientras una lista carga, cuando falla o cuando viene vacía.
struct ListStatus: View {
    let isLoading: Bool
    let errorMessage: String?
    let emptyTitle: String
    let emptySymbol: String
    let retry: () -> Void

    var body: some View {
        if let errorMessage {
            ContentUnavailableView {
                Label("No se pudo cargar", systemImage: "wifi.exclamationmark")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Reintentar", action: retry)
            }
        } else if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 48)
        } else {
            ContentUnavailableView(emptyTitle, systemImage: emptySymbol)
        }
    }
}
