import SwiftUI
import RadioBrowserKit

struct TitlebarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors

    var body: some View {
        ZStack {
            // Drag zone — only the titlebar moves the window
            TitlebarDragArea()

            // Titlebar gradient tint
            LinearGradient(
                colors: [
                    Color.black.opacity(0.02),
                    Color.black.opacity(0.05)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            // Window chrome stays LTR even when the content/UI is RTL: macOS
            // keeps the traffic lights on the left edge regardless of layout
            // direction, so the 74-pt placeholder and the right-side controls
            // must keep their physical positions.
            HStack(spacing: 0) {
                // Traffic lights placeholder area (real buttons controlled by NSWindow)
                Spacer().frame(width: 74)

                Spacer()

                // Center: title
                HStack(spacing: 6) {
                    Text(verbatim: "MyRadio")
                        .font(Typography.titlebar)
                        .foregroundStyle(colors.fg2)
                    if let name = state.currentStation?.name {
                        Text(verbatim: "—")
                            .font(Typography.titlebar)
                            .foregroundStyle(colors.fg3)
                        Text(name)
                            .font(Typography.titlebar)
                            .foregroundStyle(colors.fg2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer()

                // Right controls
                HStack(spacing: 8) {
                    DebugToggleButton()
                    SettingsButton()
                }
                .padding(.trailing, 14)
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(height: AppLayout.titlebarHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(colors.border)
                .frame(height: 0.5)
        }
    }
}

// MARK: - Debug toggle button (bug icon)

private struct DebugToggleButton: View {
    @Environment(AppState.self) private var state
    @Environment(\.appColors) private var colors
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            if state.logsVisible, let w = state.devToolsNSWindow {
                w.close()
            } else {
                openWindow(id: "devtools")
            }
        } label: {
            Image(systemName: "ladybug")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(state.logsVisible ? colors.accent.strong : colors.fg3)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(state.logsVisible ? Text("Hide DevTools") : Text("Show DevTools"))
        .accessibilityLabel(state.logsVisible ? String(localized: "Hide DevTools") : String(localized: "Show DevTools"))
    }
}

// MARK: - Settings button (gear icon)

private struct SettingsButton: View {
    @Environment(\.appColors) private var colors
    @EnvironmentObject private var updateChecker: UpdateChecker

    private var hasUpdate: Bool { updateChecker.availableUpdate != nil }

    var body: some View {
        SettingsLink {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(colors.fg3)
                .overlay(alignment: .topTrailing) {
                    if hasUpdate {
                        Circle()
                            .fill(Color(hex: 0xFF4040))
                            .frame(width: 6, height: 6)
                            .shadow(color: Color(hex: 0xFF4040), radius: 2)
                            .offset(x: 3, y: -2)
                    }
                }
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hasUpdate
              ? Text("Update available — open Preferences")
              : Text("Preferences (⌘,)"))
        .accessibilityLabel(String(localized: "Open Preferences…"))
    }
}

// MARK: - Drag area (makes only the titlebar move the window)

import AppKit

private struct TitlebarDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}

