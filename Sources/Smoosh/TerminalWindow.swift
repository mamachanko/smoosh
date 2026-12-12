import AppKit
import GhosttyTerminal
import HandcraftedAssets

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
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        terminal = TerminalView(frame: .zero)
        super.init(window: window)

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
