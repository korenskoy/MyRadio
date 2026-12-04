import SwiftUI
import AppKit

struct RootView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var colorScheme
    var onAttachWindow: ((NSWindow) -> Void)? = nil

    private var colors: AppColors {
        _ = state.systemColorEpoch  // invalidate when system accent changes
        return state.appColors(systemDark: colorScheme == .dark)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Titlebar
            TitlebarView()

            // Main split
            HStack(spacing: 0) {
                PlayerPanel()
                    .frame(width: AppLayout.playerWidth)

                BrowsePanel()
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: AppLayout.windowWidth)
        .background(colors.bgWindow)
        .background(
            WindowObserverView { window in
                state.mainWindow = window
                onAttachWindow?(window)
            }
        )
        .environment(\.appColors, colors)
        .tint(colors.accent.accent)
        .preferredColorScheme(state.theme.preferredColorScheme)
        .sheet(isPresented: Bindable(state).showAddStation) {
            AddStationModal()
                .environment(state)
                .environment(\.appColors, colors)
                .environment(\.layoutDirection, MyRadioApp.preferredLayoutDirection)
                .preferredColorScheme(state.theme.preferredColorScheme)
        }
        .sheet(isPresented: Bindable(state).showSleepTimer) {
            SleepTimerSheet()
                .environment(state)
                .environment(\.appColors, colors)
                .environment(\.layoutDirection, MyRadioApp.preferredLayoutDirection)
                .preferredColorScheme(state.theme.preferredColorScheme)
        }
    }
}

/// Reliably captures the hosting `NSWindow` whenever the view attaches to a
/// window, avoiding fragile `NSApp.windows.first` heuristics.
struct WindowObserverView: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        nsView.onWindow = onWindow
        if let window = nsView.window {
            onWindow(window)
        }
    }

    final class ObserverNSView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindow?(window)
            }
        }
    }
}
