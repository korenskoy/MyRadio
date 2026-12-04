import SwiftUI
import AppKit

/// Uses AppKit's native `resetCursorRects()` instead of the global `NSCursor`
/// push/pop stack, avoiding stuck cursors across nested hover regions, rapid
/// pointer transitions, or modal panels (`NSSavePanel`).
private struct PointingHandCursor: ViewModifier {
    var active: Bool = true

    func body(content: Content) -> some View {
        content
            .background(CursorRectView(active: active))
    }
}

private struct CursorRectView: NSViewRepresentable {
    let active: Bool

    func makeNSView(context: Context) -> CursorNSView {
        let view = CursorNSView()
        view.isActive = active
        return view
    }

    func updateNSView(_ nsView: CursorNSView, context: Context) {
        if nsView.isActive != active {
            nsView.isActive = active
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }

    final class CursorNSView: NSView {
        var isActive: Bool = true

        override func resetCursorRects() {
            super.resetCursorRects()
            if isActive {
                addCursorRect(bounds, cursor: .pointingHand)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Never steal clicks from SwiftUI controls above/beside us.
            nil
        }
    }
}

extension View {
    func pointingHandCursor(active: Bool = true) -> some View {
        modifier(PointingHandCursor(active: active))
    }
}
