import SwiftUI

/// When a paged list's last row asks for the next page, as the web's
/// `LoadMoreSentinel` (`LoadMoreSentinel.tsx:13-35`). Appearing asks once.
/// A page that does not push the row out of view (its rows filed
/// elsewhere, or too few) never makes it appear again, so the end of a
/// successful fetch asks again while the row is still visible. A failed
/// page asks nothing until the row appears again, so a failing server is
/// not retried in a loop.
public struct LoadMoreTrigger: Equatable, Sendable {
    public private(set) var isVisible = false

    public init() {}

    /// Returns whether to load the next page.
    public mutating func appear(hasNextPage: Bool, isFetching: Bool) -> Bool {
        isVisible = true
        return hasNextPage && !isFetching
    }

    public mutating func disappear() {
        isVisible = false
    }

    /// The list's next-page fetch changed. Returns whether to load the next page.
    public func fetchChanged(wasFetching: Bool, isFetching: Bool, failed: Bool, hasNextPage: Bool) -> Bool {
        wasFetching && !isFetching && !failed && isVisible && hasNextPage
    }
}

/// The last row of a paged list: a spinner while the next page loads, and
/// the trigger that loads it.
public struct LoadMoreSentinel: View {
    let hasNextPage: Bool
    let isFetchingNextPage: Bool
    let lastFetchFailed: Bool
    let onLoadMore: () -> Void
    @State private var trigger = LoadMoreTrigger()

    public init(hasNextPage: Bool, isFetchingNextPage: Bool, lastFetchFailed: Bool, onLoadMore: @escaping () -> Void) {
        self.hasNextPage = hasNextPage
        self.isFetchingNextPage = isFetchingNextPage
        self.lastFetchFailed = lastFetchFailed
        self.onLoadMore = onLoadMore
    }

    public var body: some View {
        // The spinner shows only while a page loads (`LoadMoreSentinel.tsx:39`);
        // it keeps its space so the row does not jump.
        ProgressView()
            .opacity(isFetchingNextPage ? 1 : 0)
            .frame(maxWidth: .infinity)
            .onAppear {
                if trigger.appear(hasNextPage: hasNextPage, isFetching: isFetchingNextPage) { onLoadMore() }
            }
            .onDisappear { trigger.disappear() }
            .onChange(of: isFetchingNextPage) { wasFetching, isFetching in
                if trigger.fetchChanged(
                    wasFetching: wasFetching, isFetching: isFetching, failed: lastFetchFailed, hasNextPage: hasNextPage
                ) {
                    onLoadMore()
                }
            }
    }
}
