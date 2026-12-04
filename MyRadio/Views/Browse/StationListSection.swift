import SwiftUI
import RadioBrowserKit

struct StationListSection: View {
    var title: LocalizedStringKey? = nil
    var subtitle: LocalizedStringKey? = nil
    let stations: [Station]
    var showRank: Bool = false

    @Environment(AppState.self) private var state

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if let title {
                SectionHeader(title: title, subtitle: subtitle)
            }

            ForEach(Array(stations.enumerated()), id: \.element.stationuuid) { idx, station in
                StationRow(
                    station: station,
                    index: idx,
                    isPlaying: state.currentStation?.stationuuid == station.stationuuid,
                    isFavorite: state.isFavorite(station),
                    showRank: showRank,
                    rankNumber: idx + 1,
                    onPlay: { state.play(station) },
                    onToggleFavorite: { state.toggleFavorite(station) }
                )

                if idx < stations.count - 1 {
                    Divider()
                        .padding(.leading, AppLayout.rowNumWidth + AppLayout.rowGap + AppLayout.rowPaddingH)
                }
            }
        }
        .padding(.bottom, 18)
    }
}
