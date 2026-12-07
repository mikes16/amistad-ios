import Testing
@testable import AmistadCore

@Suite("Listas por páginas")
struct PagingTests {
    private let all = Array(1...5)

    @Test func slicingCutsLikeTheAPI() {
        let first = Page(slicing: all, first: 2, after: nil)
        #expect(first.nodes == [1, 2])
        #expect(first.pageInfo == PageInfo(endCursor: "2", hasNextPage: true))

        let last = Page(slicing: all, first: 2, after: "4")
        #expect(last.nodes == [5])
        #expect(last.pageInfo == PageInfo(endCursor: nil, hasNextPage: false))
    }

    @Test func firstPageReplacesAndEmptyMeansEmpty() {
        var state = ViewState<PagedItems<Int>>.loading
        state.replace(with: Page(slicing: all, first: 2, after: nil))
        #expect(state.value?.items == [1, 2])
        #expect(state.value?.nextCursor == "2")

        state.replace(with: Page(nodes: [], pageInfo: .last))
        #expect(state == .empty)
    }

    @Test func nextPageAppendsOnlyWhereTheListWas() {
        var state = ViewState<PagedItems<Int>>.loading
        state.replace(with: Page(slicing: all, first: 2, after: nil))

        // Una página pedida con otro cursor (la lista se recargó en medio) no se agrega.
        state.append(Page(slicing: all, first: 2, after: "4"), after: "4")
        #expect(state.value?.items == [1, 2])

        state.append(Page(slicing: all, first: 2, after: "2"), after: "2")
        #expect(state.value?.items == [1, 2, 3, 4])
        #expect(state.value?.hasMore == true)

        state.append(Page(slicing: all, first: 2, after: "4"), after: "4")
        #expect(state.value?.items == all)
        #expect(state.value?.hasMore == false)
        #expect(state.value?.nextCursor == nil)
    }

    @Test func failureKeepsWhatIsOnScreen() {
        var state = ViewState<PagedItems<Int>>.loading
        state.fail(with: AppError(.offline))
        #expect(state == .failed(AppError(.offline)))

        state.replace(with: Page(slicing: all, first: 2, after: nil))
        state.fail(with: AppError(.failed))
        #expect(state.value?.items == [1, 2])
        #expect(state.error == nil)
    }
}
