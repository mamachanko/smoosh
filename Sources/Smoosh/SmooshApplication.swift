import AppKit

@MainActor
final class SmooshApplication: NSObject, NSApplicationDelegate {
    private var terminal: TerminalWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let application = NSApplication.shared
        let menu = makeMenu()
        application.mainMenu = menu
        application.windowsMenu = menu.item(withTitle: "Window")?.submenu

        let terminal = TerminalWindow()
        self.terminal = terminal
        terminal.showWindow(nil)
        application.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let application = NSMenu(title: "Smoosh")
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
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowItem.submenu = window
        menu.addItem(windowItem)
        return menu
    }
}
