import AppKit
import GhosttyTerminal

@MainActor
final class ScratchTerminal {
    private let terminalController: TerminalController
    private var controller: TerminalWindow?
    private var panel: ScratchPanel? { controller?.window as? ScratchPanel }

    init(terminalController: TerminalController) {
        self.terminalController = terminalController
    }

    func toggle() {
        if let panel, panel.isVisible {
            panel.dismiss()
            return
        }

        if panel == nil || panel?.hasClosed == true {
            makeTerminal()
        }
        guard let panel, let controller else { return }
        let pointer = NSEvent.mouseLocation
        let target = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        guard let target else { return }
        panel.place(atTopOf: target.visibleFrame)
        panel.updateAnimation()
        panel.makeFirstResponder(controller.terminal)
        // The panel takes keyboard focus while the frontmost app stays active.
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    private func makeTerminal() {
        let panel = ScratchPanel()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        do {
            let hosted = try TerminalSessionHost.local().openScratch(workingDirectory: home)
            controller = TerminalWindow(hostedTerminal: hosted, terminalController: terminalController, window: panel)
        } catch {
            controller = TerminalWindow(
                options: TerminalSurfaceOptions(workingDirectory: home),
                terminalController: terminalController, window: panel
            )
            panel.title = "Scratch Terminal · Session persistence unavailable"
            NSLog("Smoosh scratch terminal: %@", error.localizedDescription)
        }
        panel.titleVisibility = .visible
        controller?.terminal.setAccessibilityLabel("Scratch terminal")
    }
}

@MainActor
final class ScratchPanel: NSPanel {
    private(set) var hasClosed = false

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 360),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        title = "Scratch Terminal"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { true }

    override func performClose(_ sender: Any?) {
        dismiss()
    }

    override func close() {
        hasClosed = true
        super.close()
    }

    func dismiss() {
        updateAnimation()
        orderOut(nil)
    }

    func updateAnimation() {
        animationBehavior = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .none : .utilityWindow
    }

    func place(atTopOf visibleFrame: NSRect) {
        let width = min(900, max(visibleFrame.width - 32, 0))
        let height = min(360, visibleFrame.height * 0.6)
        setFrame(NSRect(x: visibleFrame.midX - width / 2, y: visibleFrame.maxY - height,
                        width: width, height: height), display: false)
    }
}
