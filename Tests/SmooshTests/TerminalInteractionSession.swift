import AppKit
import GhosttyTerminal
import Testing
@testable import Smoosh

/// A real window and PTY with disposable shell files and a named pasteboard.
@MainActor
final class TerminalInteractionSession {
    let directory: URL
    let controller: TerminalWindow
    let window: NSWindow
    let pasteboard: NSPasteboard
    private let hosted: HostedTerminal?
    private let menu: NSMenu

    var terminal: TerminalInteractionView { controller.terminal }

    init(useSessionHost: Bool = false) async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        let directory = URL(fileURLWithPath: "/tmp/smoosh-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        var completed = false
        var createdHost: HostedTerminal?
        defer {
            if !completed {
                if let createdHost { _ = try? createdHost.host.end(createdHost.reference) }
                try? FileManager.default.removeItem(at: directory)
            }
        }
        menu = SmooshApplication().makeMenu()
        let shellEnvironment = ["HOME": directory.path, "ZDOTDIR": directory.path, "HISTFILE": "/dev/null",
                                "XDG_CONFIG_HOME": directory.path, "XDG_DATA_HOME": directory.path]
        if useSessionHost {
            var environment = ProcessInfo.processInfo.environment
            environment["SMOOSH_SESSION_DIRECTORY"] = directory.appending(path: "host").path
            let host = try TerminalSessionHost.local(environment: environment)
            createdHost = try host.create(
                workingDirectory: directory.path, command: ["/bin/zsh", "-f"], environment: shellEnvironment
            )
        }
        hosted = createdHost
        if let hosted {
            controller = TerminalWindow(hostedTerminal: hosted)
        } else {
            controller = TerminalWindow(options: TerminalSurfaceOptions(
                workingDirectory: directory.path, envVars: shellEnvironment, command: "/bin/zsh -f"
            ))
        }
        window = try #require(controller.window)
        self.directory = directory
        pasteboard = NSPasteboard.withUniqueName()
        completed = true
        controller.terminal.pasteboard = pasteboard
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        do {
            try await wait("terminal focus and surface") {
                window.firstResponder === terminal && terminal.attachedSurface != nil
            }
            try enter("echo ready > shell-ready")
            try await wait("shell startup") { exists("shell-ready") }
        } catch {
            close()
            throw error
        }
    }

    func close() {
        if let hosted {
            _ = try? hosted.host.end(hosted.reference)
            TerminalSmokeTests.retireHostedWindow(controller)
        } else {
            window.close()
        }
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    func enter(_ command: String) throws {
        try #require(terminal.paste(text: command))
        try key("\r", code: 36)
    }

    func typeFindQuery(_ value: String) throws {
        let field = controller.pane.findBar.queryField
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(value, replacementRange: editor.selectedRange())
    }

    func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            ))
            if modifiers.contains(.command) && type == .keyDown {
                try performShortcut(event)
            } else if let editor = controller.pane.findBar.queryField.currentEditor(), window.firstResponder === editor {
                if type == .keyDown {
                    editor.keyDown(with: event)
                } else {
                    editor.keyUp(with: event)
                }
            } else {
                window.sendEvent(event)
            }
        }
    }

    private func performShortcut(_ event: NSEvent) throws {
        let edit = try #require(menu.items.compactMap(\.submenu).first { $0.title == "Edit" })
        let items = edit.items + edit.items.compactMap(\.submenu).flatMap(\.items)
        // The test runner never activates. Use the same responder chain within its disposable window.
        for item in items {
            guard let action = item.action else { continue }
            var responder = window.firstResponder
            while let next = responder, !next.responds(to: action) {
                responder = next.nextResponder
            }
            item.target = responder
        }
        try #require(menu.performKeyEquivalent(with: event))
    }

    func point(row: Int, column: Int, fraction: CGFloat = 0.5) throws -> NSPoint {
        let width = Int(terminal.bounds.width)
        let height = Int(terminal.bounds.height)
        let xs = (0..<width).filter {
            terminal.viewportCell(at: NSPoint(x: $0, y: height / 2))?.column == column
        }
        let ys = (0..<height).filter {
            terminal.viewportCell(at: NSPoint(x: width / 2, y: $0))?.row == row
        }
        let left = try #require(xs.first)
        let right = try #require(xs.last)
        let bottom = try #require(ys.first)
        let top = try #require(ys.last)
        let x = column == 0 ? CGFloat(right) - 6 : CGFloat(left) + CGFloat(right - left) * fraction
        return terminal.convert(NSPoint(x: x, y: CGFloat(bottom + top) / 2), to: nil)
    }

    func mouse(_ type: NSEvent.EventType, at point: NSPoint, modifiers: NSEvent.ModifierFlags = []) throws {
        let event = try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        switch type {
        case .mouseMoved: terminal.mouseMoved(with: event)
        case .leftMouseDown: terminal.mouseDown(with: event)
        case .leftMouseDragged: terminal.mouseDragged(with: event)
        case .leftMouseUp: terminal.mouseUp(with: event)
        default: preconditionFailure("Unsupported mouse event")
        }
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: name).path)
    }

    func write(_ value: String, to name: String) throws {
        try value.write(to: directory.appending(path: name), atomically: true, encoding: .utf8)
    }

    func read(_ name: String) throws -> String {
        try String(contentsOf: directory.appending(path: name), encoding: .utf8)
    }

    func wait(_ description: String, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "Timed out waiting for \(description)")
    }
}
