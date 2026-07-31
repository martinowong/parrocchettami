import AppKit
import SwiftUI

/// Clears SwiftUI's automatically chosen first responder when the view first joins a window.
/// Later activations preserve the user's keyboard focus.
struct WindowFocusResetter: NSViewRepresentable {
    func makeNSView(context: Context) -> FocusResetView {
        FocusResetView()
    }

    func updateNSView(_ nsView: FocusResetView, context: Context) {}
}

final class FocusResetView: NSView {
    private weak var preparedWindow: NSWindow?

    override var acceptsFirstResponder: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, preparedWindow !== window else { return }
        preparedWindow = window
        clearAutomaticFocus(in: window)
    }

    private func clearAutomaticFocus(in window: NSWindow) {
        DispatchQueue.main.async {
            guard window.isKeyWindow else { return }
            window.makeFirstResponder(nil)
        }
    }
}
