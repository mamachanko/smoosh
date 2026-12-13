import AppKit
import GhosttyTerminal

@MainActor
final class TerminalWindow: NSWindowController, NSWindowDelegate, TerminalSurfaceCloseDelegate,
    TerminalSurfaceClipboardConfirmationDelegate {
    let terminal: TerminalInteractionView
    let pane: TerminalPane
    var openWebLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var terminalSurface: TerminalSurface? { terminal.attachedSurface }
    private var sessionWatch: Task<Void, Never>?

    convenience init(terminalController: TerminalController, directShell: Bool = false) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if directShell {
            self.init(options: TerminalSurfaceOptions(workingDirectory: home), terminalController: terminalController)
            showSessionStatus("Direct Shell · Session ends with window")
            return
        }
        let hosted: HostedTerminal
        do {
            hosted = try TerminalSessionHost.local().openDefault(workingDirectory: home)
        } catch {
            self.init(options: TerminalSurfaceOptions(workingDirectory: home), terminalController: terminalController)
            showSessionStatus("Session persistence unavailable")
            NSLog("Smoosh: %@", error.localizedDescription)
            return
        }
        self.init(hostedTerminal: hosted, terminalController: terminalController)
    }

    convenience init(
        hostedTerminal: HostedTerminal,
        terminalController: TerminalController = TerminalPreferences.makeController(),
        window: NSWindow? = nil
    ) {
        self.init(options: hostedTerminal.options, terminalController: terminalController, window: window)
        watchSession(hostedTerminal)
        if hostedTerminal.replacedMissingSession {
            showSessionStatus("Previous session ended · New shell")
        }
    }

    private func showSessionStatus(_ status: String) {
        window?.title = status
        window?.titleVisibility = .visible
    }

    init(
        options: TerminalSurfaceOptions,
        terminalController: TerminalController = TerminalPreferences.makeController(),
        window suppliedWindow: NSWindow? = nil
    ) {
        let window = suppliedWindow ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        terminal = TerminalInteractionView(frame: .zero)
        pane = TerminalPane(terminal: terminal)
        super.init(window: window)

        window.delegate = self
        if suppliedWindow == nil { window.title = "Smoosh" }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.standardWindowButton(.closeButton)?.setAccessibilityLabel("Close")
        window.standardWindowButton(.miniaturizeButton)?.setAccessibilityLabel("Minimize")
        window.standardWindowButton(.zoomButton)?.setAccessibilityLabel("Zoom or Full Screen")
        window.minSize = NSSize(width: 300, height: 180)
        if suppliedWindow == nil { window.center() }

        terminal.setAccessibilityLabel("Terminal")
        terminal.delegate = self
        terminal.configuration = options
        terminal.controller = terminalController
        window.contentView = HandcraftedFrame(
            frame: NSRect(origin: .zero, size: window.frame.size),
            terminal: pane
        )
        window.initialFirstResponder = terminal
        window.makeFirstResponder(terminal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Smoosh windows are created in code")
    }

    deinit {
        sessionWatch?.cancel()
    }

    func windowWillClose(_ notification: Notification) {
        sessionWatch?.cancel()
        terminal.delegate = nil
        // Ghostty can initiate this close from its own surface callback. Free
        // the surface after that callback returns. Hosted sessions live in
        // tmux and survive the loss of their attachment.
        DispatchQueue.main.async { [terminal] in
            terminal.controller = nil
        }
    }

    private func watchSession(_ hosted: HostedTerminal) {
        // Ghostty holds surfaces opened with an explicit command after the
        // client exits. The exact host session determines when the shell ends.
        sessionWatch = Task.detached(priority: .background) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if (try? hosted.host.contains(hosted.reference)) == false {
                    await MainActor.run {
                        if !Task.isCancelled { self?.window?.close() }
                    }
                    return
                }
            }
        }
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
