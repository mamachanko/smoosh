import AppKit
import GhosttyTerminal

@MainActor
final class SmooshApplication: NSObject, NSApplicationDelegate {
    private var terminal: TerminalWindow?
    private var settingsWindow: SettingsWindow?
    private let settingsURL: URL
    private(set) lazy var terminalController = TerminalPreferences.makeController()
    private lazy var scratchTerminal = ScratchTerminal(terminalController: terminalController)
    private lazy var scratchHotKey = ScratchHotKey { [weak self] in self?.scratchTerminal.toggle() }
    private lazy var settings = SettingsStore(
        url: settingsURL,
        apply: { [weak self] preferences in
            if let self {
                try preferences.apply(to: self.terminalController)
            }
        },
        applyScratch: { [weak self] preferences in
            self?.scratchHotKey.apply(preferences)
        }
    )

    init(settingsURL: URL = SettingsStore.defaultURL) {
        self.settingsURL = settingsURL
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let application = NSApplication.shared
        let menu = makeMenu()
        application.mainMenu = menu
        application.windowsMenu = menu.item(withTitle: "Window")?.submenu

        _ = settings
        showTerminal()
        application.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !settings.scratch.enabled || settings.scratchShortcutError != nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        showTerminal()
        return false
    }

    private func showTerminal() {
        let terminal = TerminalWindow(
            terminalController: terminalController,
            directShell: CommandLine.arguments.dropFirst().contains("--direct")
        )
        self.terminal = terminal
        terminal.showWindow(nil)
    }

    @objc func showSettings(_ sender: Any?) {
        let controller = settingsWindow ?? SettingsWindow(store: settings)
        settingsWindow = controller
        controller.showWindow(sender)
        controller.window?.makeKeyAndOrderFront(sender)
    }

    @objc func toggleScratchTerminal(_ sender: Any?) {
        scratchTerminal.toggle()
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let application = NSMenu(title: "Smoosh")
        let settings = application.addItem(
            withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ","
        )
        settings.target = self
        application.addItem(.separator())
        application.addItem(withTitle: "Quit Smoosh", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let applicationItem = NSMenuItem()
        applicationItem.submenu = application
        menu.addItem(applicationItem)

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fileItem = NSMenuItem()
        fileItem.submenu = file
        menu.addItem(fileItem)

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        TerminalPane.addEditMenuItems(to: edit)
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)

        let window = NSMenu(title: "Window")
        let scratch = window.addItem(
            withTitle: "Toggle Scratch Terminal", action: #selector(toggleScratchTerminal(_:)), keyEquivalent: ""
        )
        scratch.target = self
        window.addItem(.separator())
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowItem.submenu = window
        menu.addItem(windowItem)
        return menu
    }
}
