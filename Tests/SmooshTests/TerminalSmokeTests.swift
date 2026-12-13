import AppKit
import GhosttyTerminal
import SwiftUI
import Testing
@testable import Smoosh

@MainActor
struct TerminalSmokeTests {
    @Test func interactiveShell() async throws {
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
        \(quoted(nvim)) -u NONE -i NONE -n +'autocmd VimEnter * call writefile(["ready"], "editor-ready")'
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
        let config = scratch.appending(path: "config.toml")
        let settingsApp = SmooshApplication(settingsURL: config)
        let started = DispatchTime.now()
        let controller = TerminalWindow(options: TerminalSurfaceOptions(
            workingDirectory: scratch.path,
            envVars: ["HISTFILE": "/dev/null", "ZDOTDIR": scratch.path],
            command: "/bin/zsh -f"
        ), terminalController: settingsApp.terminalController)
        let window = try #require(controller.window)
        defer { window.orderOut(nil) }
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        let terminal = controller.terminal
        try #require(window.firstResponder === terminal)
        try #require(terminal.layer != nil)
        #expect(terminal.controller?.lastConfigurationIssue == nil)
        #expect(terminal.controller?.backgroundColor == TerminalColor(red: 0x21, green: 0x1F, blue: 0x1D))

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
        #expect(try waitForFile("editor-ready", in: scratch) == "ready")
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
        let selectionStart = terminal.convert(NSPoint(x: 12, y: terminal.bounds.height - 12), to: nil)
        let selectionEnd = terminal.convert(NSPoint(x: 120, y: terminal.bounds.height - 12), to: nil)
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

        try checkIdleFrame(in: window)
        try captureHandcraftedWindow(controller)
        try await checkLiveSettings(in: window, terminal: terminal, using: settingsApp, config: config)
        try verifyQuitShortcut(in: window, terminal: terminal)
        try checkWindowControls(window)
    }

    private func checkLiveSettings(
        in window: NSWindow, terminal: TerminalView, using settingsApp: SmooshApplication, config: URL
    ) async throws {
        let scratch = config.deletingLastPathComponent()
        try """
        for attempt in {1..100}; do
            size=$(stty size)
            if [[ $size != $(<$1) ]]; then
                echo "$size" > "$2"
                break
            fi
            sleep 0.01
        done
        """.write(to: scratch.appending(path: "settings-resize.zsh"), atomically: true, encoding: .utf8)

        let app = NSApplication.shared
        let controller = settingsApp.terminalController
        let oldMenu = app.mainMenu
        defer { app.mainMenu = oldMenu }
        app.mainMenu = settingsApp.makeMenu()

        try enter("echo $$ > pid; stty size > settings-before", in: window)
        let pid = try waitForFile("pid", in: scratch)
        let initialGrid = try waitForFile("settings-before", in: scratch)
        let shortcut = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: ",", charactersIgnoringModifiers: ",",
            isARepeat: false, keyCode: 43
        ))
        let terminalHandledSettings = terminal.performKeyEquivalent(with: shortcut)
        #expect(!terminalHandledSettings)
        app.sendEvent(shortcut)
        let panel = try #require(app.windows.first { $0.title == "Smoosh Settings" })
        defer { panel.close() }

        let hostingView = try #require(panel.contentViewController as? NSHostingController<SettingsView>)
        let editor = hostingView.rootView.editor
        #expect(editor.fontSize == 14.0.formatted())
        let original = try String(contentsOf: config, encoding: .utf8)
        try (original + "\n[shortcuts]\nsettings = \"super+,\"\n").write(to: config, atomically: true, encoding: .utf8)
        editor.fontSize = 22.0.formatted()
        editor.apply()
        #expect(editor.editError == nil)
        let saved = try String(contentsOf: config, encoding: .utf8)
        #expect(saved.contains("font-size = 22"))
        #expect(saved.contains("[shortcuts]"))
        #expect(saved.contains("super+,"))
        window.makeKeyAndOrderFront(nil)
        try enter("echo $$ > ui-pid; source settings-resize.zsh settings-before ui-size", in: window)
        #expect(try waitForFile("ui-pid", in: scratch) == pid)
        let uiGrid = try waitForFile("ui-size", in: scratch)
        #expect(uiGrid != initialGrid)

        panel.makeKeyAndOrderFront(nil)
        try "[terminal]\nfont-size = [\n".write(to: config, atomically: true, encoding: .utf8)
        try await eventually("TOML syntax error in the settings window") {
            editor.store.fileError?.contains("Invalid TOML syntax at line") == true ? true : nil
        }
        #expect(editor.fontSize == 22.0.formatted())
        #expect(controller.renderedConfig.contains("font-size = 22"))

        try "[terminal]\nfont-size = 90\n".write(to: config, atomically: true, encoding: .utf8)
        try await eventually("out-of-range font size error") {
            editor.store.fileError?.contains("6 to 72 points") == true ? true : nil
        }
        #expect(editor.fontSize == 22.0.formatted())

        try """
        [terminal]
        font-family = "Menlo"
        font-size = 30.5
        ligatures = false

        [terminal.colors]
        background = "#101820"
        """.write(to: config, atomically: false, encoding: .utf8)
        try await eventually("updated font size in the settings window") {
            editor.fontSize == 30.5.formatted() ? true : nil
        }
        #expect(editor.store.fileError == nil)
        #expect(controller.backgroundColor == TerminalColor(red: 0x10, green: 0x18, blue: 0x20))
        #expect(controller.renderedConfig.contains("font-family = Menlo"))
        #expect(controller.renderedConfig.contains("font-feature = -calt, -liga, -dlig"))
        window.makeKeyAndOrderFront(nil)
        try enter("echo $$ > toml-pid; source settings-resize.zsh ui-size toml-size", in: window)
        #expect(try waitForFile("toml-pid", in: scratch) == pid)
        #expect(try waitForFile("toml-size", in: scratch) != uiGrid)

        let relaunched = SettingsStore(url: config)
        #expect(relaunched.fileError == nil)
        #expect(relaunched.terminal.fontFamily == "Menlo")
        #expect(relaunched.terminal.fontSize == 30.5)
        #expect(relaunched.terminal.background == "#101820")
        #expect(!relaunched.terminal.ligatures)
    }

    @discardableResult
    private func eventually<T>(_ label: String, _ ready: () -> T?) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            if let result = ready() { return result }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Timed out waiting for \(label).")
        throw CocoaError(.fileReadUnknown)
    }

    private func checkIdleFrame(in window: NSWindow) throws {
        let chrome = try #require(window.contentView)
        let layer = try #require(chrome.layer)
        window.displayIfNeeded()
        CATransaction.flush()
        let contents = try #require(layer.contents as AnyObject?)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.35))
        #expect(layer.contents as AnyObject? === contents)
        #expect(layer.animationKeys()?.isEmpty != false)
    }

    private func checkWindowControls(_ window: NSWindow) throws {
        let chrome = try #require(window.contentView)
        let frame = try #require(chrome.superview)
        let close = try #require(window.standardWindowButton(.closeButton))
        let minimize = try #require(window.standardWindowButton(.miniaturizeButton))
        let zoom = try #require(window.standardWindowButton(.zoomButton))
        for button in [close, minimize, zoom] {
            #expect(button.accessibilityLabel()?.isEmpty == false)
            let center = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: frame.superview)
            let hit = frame.hitTest(center)
            #expect(hit === button || hit?.isDescendant(of: button) == true)
        }

        let dragPoint = chrome.convert(NSPoint(x: chrome.bounds.midX, y: 34), to: chrome.superview)
        #expect(chrome.hitTest(dragPoint)?.mouseDownCanMoveWindow == true)
        #expect(!window.isMovableByWindowBackground)
        let moved = window.frame.origin.applying(CGAffineTransform(translationX: 20, y: -16))
        window.setFrameOrigin(moved)
        #expect(window.frame.origin == moved)

        window.performZoom(nil)
        #expect(window.isZoomed)
        window.performZoom(nil)
        #expect(!window.isZoomed)

        minimize.performClick(nil)
        #expect(waitForMiniaturization(true, of: window))
        window.deminiaturize(nil)
        #expect(waitForMiniaturization(false, of: window))
        let previousDelegate = window.delegate
        let closeRequest = CloseRequest()
        window.delegate = closeRequest
        defer { window.delegate = previousDelegate }
        close.performClick(nil)
        #expect(closeRequest.received)
    }

    private final class CloseRequest: NSObject, NSWindowDelegate {
        private(set) var received = false

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            received = true
            return false
        }
    }

    private func waitForMiniaturization(_ expected: Bool, of window: NSWindow) -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while window.isMiniaturized != expected && ContinuousClock.now < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return window.isMiniaturized == expected
    }

    private func captureHandcraftedWindow(_ controller: TerminalWindow) throws {
        guard let directory = ProcessInfo.processInfo.environment["SMOOSH_CAPTURE_DIRECTORY"] else { return }
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let frame = try #require(content.superview)
        window.displayIfNeeded()
        CATransaction.flush()

        for scale in [1, 2] {
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(frame.bounds.width) * scale,
                pixelsHigh: Int(frame.bounds.height) * scale, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            ))
            bitmap.size = frame.bounds.size
            frame.cacheDisplay(in: frame.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let file = URL(fileURLWithPath: directory).appending(path: "smoosh-window@\(scale)x.png")
            try png.write(to: file)
        }
    }

    private func verifyQuitShortcut(in window: NSWindow, terminal: TerminalView) throws {
        let app = NSApplication.shared
        let previousMenu = app.mainMenu
        defer { app.mainMenu = previousMenu }

        let menu = SmooshApplication().makeMenu()
        let quit = try #require(menu.items.first?.submenu?.item(withTitle: "Quit Smoosh"))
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
