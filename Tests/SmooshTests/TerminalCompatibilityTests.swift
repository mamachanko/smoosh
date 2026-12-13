import AppKit
import CoreGraphics
import GhosttyTerminal
import IOSurface
import Testing
@testable import Smoosh

extension TerminalSmokeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMOOSH_COMPATIBILITY_DIRECTORY"] != nil))
    func terminalCompatibility() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["SMOOSH_COMPATIBILITY_DIRECTORY"])
        let scratch = URL(fileURLWithPath: path, isDirectory: true)
        let tmux = try executable("tmux")
        let nvim = try URL(fileURLWithPath: executable("nvim")).path
        let hostDirectory = scratch.appendingPathComponent("host")
        let socket = hostDirectory.appendingPathComponent("s").path
        let host = try TerminalSessionHost(executable: tmux, directory: hostDirectory)
        let worker = scratch.appendingPathComponent("fixture.py").path
        let home = scratch.appendingPathComponent("home").path
        let environment = ["HOME": home, "ZDOTDIR": home, "HISTFILE": "/dev/null"]

        let application = NSApplication.shared
        let originalDelegate = application.delegate
        let delegate = TestApplicationDelegate()
        application.delegate = delegate
        defer {
            application.delegate = originalDelegate
            withExtendedLifetime(delegate) {}
        }
        application.setActivationPolicy(.regular)
        application.finishLaunching()
        let preferences = TerminalPreferences.makeController()

        let local = scratch.appendingPathComponent("local")
        let remote = scratch.appendingPathComponent("remote")
        let commands = [
            (local, ["/usr/bin/python3", worker, "workflow", local.path, nvim]),
            (remote, ["/usr/bin/ssh", "-F", scratch.appendingPathComponent("client.conf").path, "-tt", "smoosh-test"]),
        ]
        for (directory, command) in commands {
            let hosted = try host.create(workingDirectory: directory.path, command: command, environment: environment)
            defer { _ = try? host.end(hosted.reference) }
            try await withHostedWindow(hosted, tmux: tmux, socket: socket, preferences: preferences) { controller, window in
                try await exerciseEditor(in: controller, window: window, directory: directory)
                if directory == remote {
                    #expect(try waitForFile("remote-pty", in: directory) == "loopback")
                }
                try await exerciseResizing(in: controller, window: window, directory: directory)
            }
        }

        let render = ["/usr/bin/python3", worker, "render", local.path]
        let hosted = try host.create(workingDirectory: local.path, command: render, environment: environment)
        defer { _ = try? host.end(hosted.reference) }
        try await withHostedWindow(hosted, tmux: tmux, socket: socket, preferences: preferences) { controller, _ in
            try await checkRendering(in: controller, graphicsExpected: false)
        }

        let direct = TerminalWindow(options: TerminalSurfaceOptions(
            workingDirectory: local.path, envVars: environment,
            command: render.map(quoted).joined(separator: " "),
            waitAfterCommand: false
        ), terminalController: preferences)
        let window = try #require(direct.window)
        defer { Self.retireHostedWindow(direct) }
        direct.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        try await checkRendering(in: direct, graphicsExpected: true)
        try sendKey("q", keyCode: 12, to: window)
    }

    private func exerciseEditor(in controller: TerminalWindow, window: NSWindow, directory: URL) async throws {
        let terminal = controller.terminal
        try await waitForSurfaceText("smoosh primary screen", in: controller)
        try sendKey("e", keyCode: 14, to: window)
        try await waitForSurfaceText("smoosh alternate editor", in: controller)
        #expect(controller.terminalSurface?.readSelection()?.contains("smoosh primary screen") == false)
        let mouseReported = terminal.isMouseCaptured
        #expect(mouseReported)

        let cursor = try cell(column: 5, row: 1, in: terminal)
        try mouse(.leftMouseDown, at: cursor, in: terminal)
        try mouse(.leftMouseUp, at: cursor, in: terminal)
        try sendKey("s", keyCode: 1, to: window)
        #expect(try waitForFile("editor-state", in: directory) == "2\n6\nsmoosh alternate editor\nabcdefghijklmnop")
        try FileManager.default.removeItem(at: directory.appendingPathComponent("editor-state"))

        try sendKey("\u{f703}", keyCode: 124, to: window)
        try sendKey("x", keyCode: 7, to: window)
        try sendKey("s", keyCode: 1, to: window)
        #expect(try waitForFile("editor-state", in: directory) == "2\n7\nsmoosh alternate editor\nabcdefhijklmnop")

        try sendKey("q", keyCode: 12, to: window)
        #expect(try waitForFile("editor-exit", in: directory) == "0")
        let deadline = ContinuousClock.now + .seconds(5)
        while terminal.isMouseCaptured && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        let mouseReleased = !terminal.isMouseCaptured
        #expect(mouseReleased)

        let start = try cell(column: 0, row: 0, in: terminal)
        let end = try cell(column: 21, row: 0, in: terminal)
        try mouse(.leftMouseDown, at: start, in: terminal)
        try mouse(.leftMouseDragged, at: end, in: terminal)
        try mouse(.leftMouseUp, at: end, in: terminal)
        let restoredText = controller.terminalSurface?.readSelection()?.trimmingCharacters(in: .whitespaces)
        #expect(restoredText == "smoosh primary screen")
    }

    private func exerciseResizing(in controller: TerminalWindow, window: NSWindow, directory: URL) async throws {
        try #require(try waitForFile("stream-ready", in: directory) == "ready")
        try sendKey("g", keyCode: 5, to: window)
        try await waitForSurfaceText("redraw -", in: controller)
        var previous = try parseGrid(waitForFile("grid", in: directory))
        var sizes = ["\(previous.columns)×\(previous.rows)"]
        let steps: [(CGFloat, CGFloat, String, UInt16)] = [
            (720, 410, "a", 0), (950, 590, "s", 1), (810, 460, "d", 2), (910, 540, "f", 3),
        ]
        for (width, height, key, keyCode) in steps {
            window.setContentSize(NSSize(width: width, height: height))
            let deadline = ContinuousClock.now + .seconds(5)
            var grid = previous
            while ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(30))
                grid = try parseGrid(waitForFile("grid", in: directory))
                controller.terminal.performBindingAction("select_all")
                if let viewport = controller.terminal.selectionRegion,
                   grid.columns == viewport.columns, grid.rows == viewport.rows,
                   grid.columns != previous.columns, grid.rows != previous.rows, grid.signals > previous.signals {
                    break
                }
            }
            let viewport = try #require(controller.terminal.selectionRegion)
            try #require(grid.columns == viewport.columns && grid.rows == viewport.rows,
                         "The process PTY was \(grid.columns)×\(grid.rows), but the rendered grid was \(viewport.columns)×\(viewport.rows).")
            try #require(grid.columns != previous.columns && grid.rows != previous.rows && grid.signals > previous.signals,
                         "Expected both PTY dimensions and the SIGWINCH count to change.")
            try sendKey(key, keyCode: keyCode, to: window)
            let acknowledged = try parseGrid(waitForFile("key-\(key)", in: directory))
            #expect(acknowledged.columns == grid.columns && acknowledged.rows == grid.rows)
            #expect(acknowledged.signals >= grid.signals)
            try await waitForSurfaceText("redraw \(key) \(grid.columns)x\(grid.rows)", in: controller)
            sizes.append("\(grid.columns)×\(grid.rows)")
            previous = grid
        }
        try sendKey("q", keyCode: 12, to: window)
        let lines = try #require(Int(waitForFile("stream-done", in: directory)))
        #expect(lines >= 1_000)
        print("\(directory.lastPathComponent) terminal: \(lines) output lines across \(sizes.joined(separator: " → ")).")
    }

    private func parseGrid(_ value: String) throws -> (columns: Int, rows: Int, signals: Int) {
        let parts = value.split(separator: " ").compactMap { Int($0) }
        try #require(parts.count == 3, "Malformed PTY grid report: \(value)")
        return (parts[0], parts[1], parts[2])
    }

    private func cell(column: Int, row: Int, in terminal: TerminalView) throws -> NSPoint {
        let x = stride(from: 1.0, to: terminal.bounds.width, by: 1).filter {
            terminal.viewportCell(at: NSPoint(x: $0, y: terminal.bounds.midY))?.column == column
        }
        let y = stride(from: 1.0, to: terminal.bounds.height, by: 1).filter {
            terminal.viewportCell(at: NSPoint(x: terminal.bounds.midX, y: $0))?.row == row
        }
        try #require(!x.isEmpty && !y.isEmpty)
        return NSPoint(x: x[x.count / 2], y: y[y.count / 2])
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint, in terminal: TerminalView) throws {
        let window = try #require(terminal.window)
        let event = try #require(NSEvent.mouseEvent(
            with: type, location: terminal.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        switch type {
        case .leftMouseDown: terminal.mouseDown(with: event)
        case .leftMouseDragged: terminal.mouseDragged(with: event)
        case .leftMouseUp: terminal.mouseUp(with: event)
        default: Issue.record("Unexpected mouse event type.")
        }
    }

    private func checkRendering(in controller: TerminalWindow, graphicsExpected: Bool) async throws {
        try await waitForSurfaceText("smoosh render reference", in: controller)
        // SGR colors enter in sRGB. Ghostty stores their Display P3
        // equivalents in the Metal buffer. Kitty uses the raw image bytes.
        let swatches = [(37, 115, 169), (217, 97, 43)]
        let displayP3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let converted = try swatches.map { red, green, blue in
            let color = CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
            let components = try #require(color.converted(to: displayP3, intent: .relativeColorimetric, options: nil)?.components)
            return (Int((components[0] * 255).rounded()), Int((components[1] * 255).rounded()), Int((components[2] * 255).rounded()))
        }
        let image = [(0, 241, 161), (223, 42, 167)]
        let deadline = ContinuousClock.now + .seconds(5)
        var counts: [Int] = []
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(40))
            let samples = pixelCounts(in: controller.terminal, for: swatches + converted + image)
            if samples.count == 6 {
                counts = [max(samples[0], samples[2]), max(samples[1], samples[3]), samples[4], samples[5]]
            }
            if counts.count == 4 && counts[0] > 20 && counts[1] > 20 &&
                (!graphicsExpected || (counts[2] > 20 && counts[3] > 20)) {
                break
            }
        }
        try #require(counts.count == 4, "Expected a readable Metal IOSurface.")
        #expect(counts[0] > 20 && counts[1] > 20, "Expected both full RGB swatches. Pixel counts: \(counts)")
        if graphicsExpected {
            #expect(counts[2] > 20 && counts[3] > 20, "Expected both halves of the Kitty image. Pixel counts: \(counts)")
        } else {
            let imageAbsent = counts[2] == 0 && counts[3] == 0
            let imageComplete = counts[2] > 20 && counts[3] > 20
            #expect(imageAbsent || imageComplete, "Expected tmux to omit the image or render both halves.")
        }
        print("Rendered RGB and Kitty pixel counts (\(graphicsExpected ? "direct" : "hosted")): \(counts)")
    }

    private func pixelCounts(in terminal: TerminalView, for colors: [(Int, Int, Int)]) -> [Int] {
        guard let contents = terminal.layer?.contents,
              CFGetTypeID(contents as CFTypeRef) == IOSurfaceGetTypeID() else { return [] }
        let surface = contents as! IOSurfaceRef
        // Ghostty's embedded Metal layer uses BGRA8.
        guard IOSurfaceGetBytesPerElement(surface) == 4, IOSurfaceLock(surface, .readOnly, nil) == 0 else { return [] }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let bytes = IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
        let strideBytes = IOSurfaceGetBytesPerRow(surface)
        var counts = Array(repeating: 0, count: colors.count)
        for y in stride(from: 0, to: IOSurfaceGetHeight(surface), by: 4) {
            for x in stride(from: 0, to: IOSurfaceGetWidth(surface), by: 4) {
                let offset = y * strideBytes + x * 4
                let rgb = (Int(bytes[offset + 2]), Int(bytes[offset + 1]), Int(bytes[offset]))
                for (index, color) in colors.enumerated()
                    where abs(rgb.0 - color.0) <= 2 && abs(rgb.1 - color.1) <= 2 && abs(rgb.2 - color.2) <= 2 {
                    counts[index] += 1
                }
            }
        }
        return counts
    }
}
