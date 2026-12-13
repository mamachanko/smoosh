import AppKit
import GhosttyTerminal

@MainActor
class TerminalInputView: TerminalView {
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didMoveNotification, object: window)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowDidMove(_:)), name: NSWindow.didMoveNotification, object: window
            )
        }
        invalidateCompositionPosition()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateCompositionPosition()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        invalidateCompositionPosition()
    }

    @objc private func windowDidMove(_ notification: Notification) {
        invalidateCompositionPosition()
    }

    private func invalidateCompositionPosition() {
        if hasMarkedText() {
            inputContext?.invalidateCharacterCoordinates()
        }
    }
}
