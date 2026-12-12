import AppKit
import GhosttyTerminal

@MainActor
final class TerminalWindow: NSWindowController, TerminalSurfaceCloseDelegate, TerminalSurfaceClipboardConfirmationDelegate {
    let terminal: TerminalView
    private(set) var hostedTerminal: HostedTerminal?

    convenience init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let hosted: HostedTerminal
        do {
            hosted = try TerminalSessionHost.local().openDefault(workingDirectory: home)
        } catch {
            self.init(options: TerminalSurfaceOptions(workingDirectory: home))
            window?.subtitle = "Session persistence unavailable"
            NSLog("Smoosh: %@", error.localizedDescription)
            return
        }
        self.init(hostedTerminal: hosted)
    }

    convenience init(hostedTerminal: HostedTerminal) {
        self.init(options: hostedTerminal.options)
        self.hostedTerminal = hostedTerminal
        if hostedTerminal.replacedMissingSession {
            window?.subtitle = "Previous session ended · New shell"
        }
    }

    init(options: TerminalSurfaceOptions) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        terminal = TerminalView(frame: NSRect(origin: .zero, size: window.contentLayoutRect.size))
        super.init(window: window)

        window.title = "Smoosh"
        window.minSize = NSSize(width: 300, height: 180)
        window.center()

        terminal.setAccessibilityLabel("Terminal")
        terminal.delegate = self
        terminal.configuration = options
        terminal.controller = TerminalController { configuration in
            configuration.withCustom("shell-integration", "none")
            // Give the native Quit menu item the shortcut when the terminal has focus.
            configuration.withCustom("keybind", "super+q=unbind")
        }
        window.contentView = terminal
        window.initialFirstResponder = terminal
        window.makeFirstResponder(terminal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Smoosh windows are created in code")
    }

    func terminalDidClose(processAlive: Bool) {
        if processAlive {
            window?.performClose(nil)
        } else {
            window?.close()
        }
    }

    func terminalDidRequestClipboardConfirmation(_ request: TerminalClipboardConfirmationRequest) {
        guard request.kind == .paste, let window else {
            request.respond(allow: false)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Paste into Terminal?"
        alert.informativeText = "This paste contains text that can run commands in the current shell."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Paste")
        alert.beginSheetModal(for: window) { response in
            request.respond(allow: response == .alertSecondButtonReturn)
        }
    }
}
