import AppKit
import GhosttyTerminal
import HandcraftedAssets

@MainActor
final class TerminalWindow: NSWindowController, NSWindowDelegate, TerminalSurfaceCloseDelegate,
    TerminalSurfaceClipboardConfirmationDelegate, TerminalSurfaceLifecycleDelegate {
    let terminal: TerminalView
    private(set) weak var terminalSurface: TerminalSurface?
    private var sessionWatch: Task<Void, Never>?

    convenience init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let hosted: HostedTerminal
        do {
            hosted = try TerminalSessionHost.local().openDefault(workingDirectory: home)
        } catch {
            self.init(options: TerminalSurfaceOptions(workingDirectory: home))
            showSessionStatus("Session persistence unavailable")
            NSLog("Smoosh: %@", error.localizedDescription)
            return
        }
        self.init(hostedTerminal: hosted)
    }

    convenience init(hostedTerminal: HostedTerminal) {
        self.init(options: hostedTerminal.options)
        watchSession(hostedTerminal)
        if hostedTerminal.replacedMissingSession {
            showSessionStatus("Previous session ended · New shell")
        }
    }

    private func showSessionStatus(_ status: String) {
        window?.title = status
        window?.titleVisibility = .visible
    }

    init(options: TerminalSurfaceOptions) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        terminal = TerminalInputView(frame: .zero)
        super.init(window: window)

        window.delegate = self
        window.title = "Smoosh"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.standardWindowButton(.closeButton)?.setAccessibilityLabel("Close")
        window.standardWindowButton(.miniaturizeButton)?.setAccessibilityLabel("Minimize")
        window.standardWindowButton(.zoomButton)?.setAccessibilityLabel("Zoom or Full Screen")
        window.minSize = NSSize(width: 300, height: 180)
        window.center()

        terminal.setAccessibilityLabel("Terminal")
        terminal.delegate = self
        terminal.configuration = options
        let colors = TerminalConfiguration.afterglow
            .background("#211F1D")
            .foreground("#F3E9D2")
            .cursorColor("#FF7043")
            .selectionBackground("#FF7043")
            .selectionForeground("#211F1D")
        terminal.controller = TerminalController(theme: TerminalTheme(light: colors, dark: colors)) { configuration in
            configuration.withCustom("shell-integration", "none")
            // Give the native Quit menu item the shortcut when the terminal has focus.
            configuration.withCustom("keybind", "super+q=unbind")
            configuration.withWindowPaddingX(10)
            configuration.withWindowPaddingY(8)
            if let family = HandcraftedAssets.terminalFontFamily {
                configuration.withFontFamily(family)
            }
        }
        window.contentView = HandcraftedFrame(
            frame: NSRect(origin: .zero, size: window.frame.size),
            terminal: terminal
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

    func terminalDidAttachSurface(_ surface: TerminalSurface) {
        terminalSurface = surface
    }

    func terminalDidDetachSurface() {
        terminalSurface = nil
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
