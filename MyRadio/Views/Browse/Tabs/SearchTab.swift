import SwiftUI
import RadioBrowserKit

struct SearchTab: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        let trimmedQuery = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 0) {
            ToolbarRow(subtitle: trimmedQuery.isEmpty
                       ? "Type to search radio-browser.info"
                       : (state.isSearching
                          ? "Searching…"
                          : "\(state.searchResults.count) results for \"\(trimmedQuery)\"")) {
                EmptyView()
            }

            if state.isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if state.searchResults.isEmpty && !trimmedQuery.isEmpty {
                ContentUnavailableView.search(text: trimmedQuery)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                StationListSection(stations: state.searchResults)
            }
        }
        // .task(id:) debounces (one request per typing pause) and cancels the
        // previous search when the query changes, so out-of-order responses can't
        // overwrite newer results.
        .task(id: state.searchQuery) {
            guard !state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                await state.performSearch()
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await state.performSearch()
        }
    }
}
