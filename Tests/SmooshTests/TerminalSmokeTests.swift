import AppKit
import GhosttyTerminal
import Testing
@testable import Smoosh

@MainActor
struct TerminalSmokeTests {
    @Test func interactiveShell() throws {
        let local = FileManager.default
        let scratch = local.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try local.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? local.removeItem(at: scratch) }

        let nvim = try #require(
            (ProcessInfo.processInfo.environment["PATH"] ?? "")
                .split(separator: ":")
                .map { "\($0)/nvim" }
                .first { local.isExecutableFile(atPath: $0) },
            "Install Neovim and put nvim on PATH before running this smoke test."
        )
        try """
        call setline(1, ["unsaved reattach buffer", "keep this cursor position"])
        call cursor(2, 7)
        autocmd VimEnter * call writefile([string(getpid()), string(&lines), string(&columns)], "editor-ready")
        nnoremap <silent> X :call writefile([string(getpid()), string(line('.')), string(col('.')), string(&lines), string(&columns)] + getline(1, '$'), "editor-state")<CR>
        """.write(to: scratch.appendingPathComponent("editor.vim"), atomically: true, encoding: .utf8)
        try """
        \(quoted(nvim)) -u NONE -i NONE -n -S editor.vim
        echo $? > editor-status
        """.write(to: scratch.appendingPathComponent("editor.zsh"), atomically: true, encoding: .utf8)
        try """
        for attempt in {1..100}; do
            size=$(stty size)
            if [[ $size != $(<before) ]]; then
                echo "$size" > after
                break
            fi
            sleep 0.01
        done
        """.write(to: scratch.appendingPathComponent("resize.zsh"), atomically: true, encoding: .utf8)
        try """
        echo streaming > stream-start
        for batch in {1..20}; do
            yes 'smoosh streaming output' | head -n 2500
            sleep 0.015
        done
        echo finished > stream-done
        """.write(to: scratch.appendingPathComponent("stream.zsh"), atomically: true, encoding: .utf8)

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        let started = DispatchTime.now()
        let host = try TerminalSessionHost.local(environment: [
            "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "",
            "SMOOSH_SESSION_DIRECTORY": scratch.appendingPathComponent("host").path,
        ])
        let hosted = try host.create(
            workingDirectory: scratch.path,
            command: ["/bin/zsh", "-f"],
            environment: ["HISTFILE": "/dev/null", "ZDOTDIR": scratch.path]
        )
        defer { _ = try? host.end(hosted.reference) }
        var controller = TerminalWindow(hostedTerminal: hosted)
        var window = try #require(controller.window)
        defer { window.close() }
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        var terminal = controller.terminal
        try #require(window.firstResponder === terminal)
        try #require(terminal.layer != nil)

        try enter("stty size > before; tty > tty", in: window)
        let before = try waitForFile("before", in: scratch)
        print("Smoosh first window and shell response: \(milliseconds(since: started)) ms")
        #expect(try waitForFile("tty", in: scratch).hasPrefix("/dev/ttys"))
        print("Smoosh initial PTY grid: \(before)")

        window.setContentSize(NSSize(width: 720, height: 410))
        try enter("source resize.zsh", in: window)
        let after = try waitForFile("after", in: scratch)
        #expect(before != after)
        print("Smoosh resized PTY grid: \(after)")

        try enter("source editor.zsh", in: window)
        let initialEditor = try waitForFile("editor-ready", in: scratch).components(separatedBy: .newlines)
        window.close()
        let attachment = try host.attachment(for: hosted.reference)
        let reattached = try #require(attachment)
        controller = TerminalWindow(hostedTerminal: reattached)
        window = try #require(controller.window)
        terminal = controller.terminal
        window.setContentSize(NSSize(width: 840, height: 480))
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        try sendKey("X", keyCode: 7, modifiers: .shift, to: window)
        let editor = try waitForFile("editor-state", in: scratch).components(separatedBy: .newlines)
        #expect(editor.first == initialEditor.first)
        #expect(Array(editor.dropFirst().prefix(2)) == ["2", "7"])
        #expect(Array(editor.dropFirst(3).prefix(2)) != Array(initialEditor.dropFirst()))
        #expect(Array(editor.suffix(2)) == ["unsaved reattach buffer", "keep this cursor position"])
        try sendKey("\u{1b}", keyCode: 53, to: window)
        try enter(":q!", in: window)
        #expect(try waitForFile("editor-status", in: scratch) == "0")
        try enter("echo returned > editor-exit", in: window)
        #expect(try waitForFile("editor-exit", in: scratch) == "returned")

        try enter("source stream.zsh", in: window)
        #expect(try waitForFile("stream-start", in: scratch) == "streaming")
        try enter("echo received > stream-exit", in: window)
        #expect(!local.fileExists(atPath: scratch.appendingPathComponent("stream-done").path))
        #expect(try waitForFile("stream-exit", in: scratch) == "received")

        for name in ["key-a", "key-b", "key-c", "key-d", "key-e"] {
            try enter("echo ready > \(name)-ready; read -k 1 answer; echo $answer > \(name)", in: window)
            _ = try waitForFile("\(name)-ready", in: scratch)
            let started = DispatchTime.now()
            try sendKey("a", keyCode: 0, to: window)
            #expect(try waitForFile(name, in: scratch) == "a")
            print("Smoosh warm key-to-PTY acknowledgement: \(milliseconds(since: started)) ms")
        }

        try enter("clear; echo smoosh-selection; echo ready > selection-ready", in: window)
        _ = try waitForFile("selection-ready", in: scratch)
        let selectionStart = terminal.convert(NSPoint(x: 4, y: terminal.bounds.height - 8), to: nil)
        let selectionEnd = terminal.convert(NSPoint(x: 120, y: terminal.bounds.height - 8), to: nil)
        let gesture: [(NSEvent.EventType, NSPoint, (NSEvent) -> Void)] = [
            (.leftMouseDown, selectionStart, terminal.mouseDown(with:)),
            (.leftMouseDragged, selectionEnd, terminal.mouseDragged(with:)),
            (.leftMouseUp, selectionEnd, terminal.mouseUp(with:)),
        ]
        for (type, location, deliver) in gesture {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            deliver(event)
        }
        #expect(terminal.selectionRegion != nil)
        try verifyQuitShortcut(in: window, terminal: terminal)
    }

    private func verifyQuitShortcut(in window: NSWindow, terminal: TerminalView) throws {
        let app = NSApplication.shared
        let previousMenu = app.mainMenu
        defer { app.mainMenu = previousMenu }

        let menu = SmooshApplication().makeMenu()
        let quit = try #require(menu.items.first?.submenu?.items.first)
        #expect(quit.action == #selector(NSApplication.terminate(_:)))
        let recorder = QuitRecorder()
        quit.target = recorder
        quit.action = #selector(QuitRecorder.recordQuit(_:))
        app.mainMenu = menu

        try #require(window.firstResponder === terminal)
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "q", charactersIgnoringModifiers: "q",
            isARepeat: false, keyCode: 12
        ))
        let terminalHandledQuit = terminal.performKeyEquivalent(with: event)
        try #require(!terminalHandledQuit, "The focused terminal must leave Command-Q for the app menu.")
        app.sendEvent(event)
        #expect(recorder.count == 1)
    }

    private final class QuitRecorder: NSObject {
        private(set) var count = 0

        @objc func recordQuit(_ sender: Any?) {
            count += 1
        }
    }

    private func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func enter(_ line: String, in window: NSWindow) throws {
        let keys: [Character: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
            "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16,
            "t": 17, "1": 18, "-": 27, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37,
            "j": 38, "k": 40, ";": 41, "n": 45, "m": 46, " ": 49, ".": 47,
        ]
        let shifted: [Character: UInt16] = [":": 41, "!": 18, ">": 47, "$": 21]
        for character in line {
            let code = try #require(keys[character] ?? shifted[character], "Unsupported smoke-test key \(character)")
            try sendKey(String(character), keyCode: code, modifiers: shifted[character] != nil ? .shift : [], to: window)
        }
        try sendKey("\r", keyCode: 36, to: window)
    }

    private func sendKey(
        _ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], to window: NSWindow
    ) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: keyCode
            ))
            window.sendEvent(event)
        }
    }

    private func waitForFile(_ name: String, in directory: URL) throws -> String {
        let url = directory.appendingPathComponent(name)
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if let value = try? String(contentsOf: url, encoding: .utf8) {
                let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002))
        }
        Issue.record("Timed out waiting for the real PTY to produce \(name).")
        throw CocoaError(.fileReadNoSuchFile)
    }

    private func milliseconds(since started: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
    }
}
