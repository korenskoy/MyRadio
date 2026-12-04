import SwiftUI
import AppKit
import UserNotifications

@main
struct MyRadioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var state = AppState()

    /// Resolved once per launch from the active bundle localization. On macOS
    /// SwiftUI does NOT auto-flip `\.layoutDirection` from the system locale
    /// the way iOS does — every root view has to opt in explicitly. The
    /// language picker writes `AppleLanguages` and asks for a restart; on the
    /// next launch `Bundle.main.preferredLocalizations` reflects that pick,
    /// and this property turns it into the matching SwiftUI direction.
    static var preferredLayoutDirection: LayoutDirection {
        let preferred = Bundle.main.preferredLocalizations.first ?? "en"
        let code = Locale(identifier: preferred).language.languageCode?.identifier ?? preferred
        return Locale.Language(identifier: code).characterDirection == .rightToLeft
            ? .rightToLeft
            : .leftToRight
    }

    var body: some Scene {
        // `Window` (not `WindowGroup`): a single unique window — removes the
        // File ▸ New Window command and keeps the app strictly single-window.
        Window("MyRadio", id: "main") {
            RootView(onAttachWindow: { window in
                appDelegate.attachMainWindow(window)
            })
            .environment(state)
            .environmentObject(state.updateChecker)
            .ignoresSafeArea()
            .environment(\.layoutDirection, Self.preferredLayoutDirection)
            .onAppear { appDelegate.state = state }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: AppLayout.windowWidth, height: AppLayout.windowHeight)
        .commands {
            AppShortcuts(state: state)
        }

        // DevTools intentionally pinned to LTR — it's developer tooling kept in
        // English regardless of the user's chosen language (see DebugTab.label).
        Window("DevTools", id: "devtools") {
            DevToolsWindowRoot()
                .environment(state)
                .environment(\.layoutDirection, .leftToRight)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 900, height: 480)

        Settings {
            PreferencesWindow()
                .environment(state)
                .environmentObject(state.updateChecker)
                .environment(\.layoutDirection, Self.preferredLayoutDirection)
        }
    }
}

// MARK: - Application commands (menu bar + keyboard shortcuts)

private struct AppShortcuts: Commands {
    let state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Playback") {
            Button("Play / Pause") { state.togglePlayPause() }
                .keyboardShortcut("p", modifiers: .command)
            Button(state.isMiniMode
                   ? String(localized: "Exit Mini Player")
                   : String(localized: "Enter Mini Player")) {
                state.toggleMiniMode()
            }
            .keyboardShortcut("m", modifiers: [.control, .command])
            Divider()
            Button("Sleep Timer…") {
                state.activateMainWindow()
                state.showSleepTimer = true
            }
            .keyboardShortcut("t", modifiers: [.shift, .command])
        }
        CommandGroup(after: .newItem) {
            Button("Add Custom Station…") {
                state.activateMainWindow()
                state.showAddStation = true
            }
            .keyboardShortcut("n", modifiers: .command)
        }
        CommandGroup(after: .textEditing) {
            Button("Find Stations…") {
                state.activateMainWindow()
                state.activeTab = .search
                state.searchFocusRequest = UUID()
            }
            .keyboardShortcut("f", modifiers: .command)
        }
        CommandGroup(after: .toolbar) {
            Button(state.logsVisible
                   ? String(localized: "Hide DevTools")
                   : String(localized: "Show DevTools")) {
                if state.logsVisible, let w = state.devToolsNSWindow {
                    w.close()
                } else {
                    openWindow(id: "devtools")
                }
            }
            .keyboardShortcut("i", modifiers: [.option, .command])
        }
    }
}

// MARK: - Window configuration via AppDelegate pattern

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private weak var mainWindow: NSWindow?
    private var resizeObserver: NSObjectProtocol?
    /// Set from the main window's onAppear so we can consult `confirmQuit`
    /// and the current playback state when the app is about to terminate.
    weak var state: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // Single-window app: kill macOS window tabbing so the View menu drops
        // "Show Tab Bar" / "Show All Tabs" (and Merge/Move Tab items).
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func attachMainWindow(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        if let obs = resizeObserver {
            NotificationCenter.default.removeObserver(obs)
            resizeObserver = nil
        }
        mainWindow = window
        configureMainWindow(window)
        window.delegate = self
        // Give the window one layout pass before we reposition.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak window] in
            guard let self, let window else { return }
            self.alignTrafficLights(in: window)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let state, state.confirmQuit, state.isPlaying {
            let alert = NSAlert()
            alert.messageText = String(localized: "Quit MyRadio?")
            alert.informativeText = String(localized: "Audio is currently playing. Quitting will stop the stream.")
            alert.alertStyle = .warning
            alert.addButton(withTitle: String(localized: "Quit"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            if alert.runModal() != .alertFirstButtonReturn {
                return .terminateCancel
            }
        }
        // Real quit path only — flush the in-flight listening session so it
        // isn't lost (the async writers won't run once we return terminateNow).
        state?.flushOnTerminate()
        return .terminateNow
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard sender === mainWindow else { return frameSize }
        return NSSize(width: AppLayout.windowWidth, height: AppLayout.windowHeight)
    }

    // Re-apply on key focus in case macOS reset positions.
    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === mainWindow else { return }
        alignTrafficLights(in: window)
    }

    private func configureMainWindow(_ window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.styleMask.insert(.fullSizeContentView)
        window.styleMask.remove(.resizable)
        let size = NSSize(width: AppLayout.windowWidth, height: AppLayout.windowHeight)
        window.minSize = size
        window.maxSize = size
        window.setContentSize(size)
        window.standardWindowButton(.zoomButton)?.isEnabled = false

        // SwiftUI can restore .resizable — strip it only when actually present.
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didUpdateNotification,
            object: window,
            queue: .main
        ) { [weak window] _ in
            guard let window, window.styleMask.contains(.resizable) else { return }
            window.styleMask.remove(.resizable)
        }
    }

    // Centers traffic lights at the vertical midpoint of our 38-pt titlebar.
    // Uses contentView coordinates (fills full window via fullSizeContentView)
    // so the calculation is independent of the system titlebar's internal height.
    private func alignTrafficLights(in window: NSWindow) {
        guard let cv = window.contentView else { return }
        let centerFromTop = AppLayout.titlebarHeight / 2          // 19 pt from window top
        let cvH = cv.bounds.height
        let targetYinCV: CGFloat = cv.isFlipped ? centerFromTop : cvH - centerFromTop

        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let btn = window.standardWindowButton(type),
                  let sv  = btn.superview else { continue }
            let targetInSV = sv.convert(NSPoint(x: 0, y: targetYinCV), from: cv)
            let newY = targetInSV.y - btn.frame.height / 2
            guard abs(btn.frame.origin.y - newY) > 0.5 else { continue }
            btn.setFrameOrigin(NSPoint(x: btn.frame.origin.x, y: newY))
        }
    }
}

// MARK: - Notification presentation while app is foregrounded

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
