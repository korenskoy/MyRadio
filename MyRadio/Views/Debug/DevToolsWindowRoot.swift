import SwiftUI
import AppKit

struct DevToolsWindowRoot: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var colorScheme

    private var colors: AppColors {
        _ = state.systemColorEpoch
        return state.appColors(systemDark: colorScheme == .dark)
    }

    var body: some View {
        DebugPanel()
            .environment(\.appColors, colors)
            .preferredColorScheme(state.theme.preferredColorScheme)
            .frame(minWidth: 700, minHeight: 300)
            .background(
                WindowObserverView { window in
                    window.title = "DevTools — MyRadio"
                    window.minSize = NSSize(width: 700, height: 300)
                    state.devToolsNSWindow = window
                }
            )
            .onAppear  { state.logsVisible = true }
            .onDisappear {
                state.logsVisible = false
                state.devToolsNSWindow = nil
            }
    }
}
