import AppKit
import GhosttyTerminal
import os
import Testing
@testable import Smoosh

@MainActor
struct TerminalInternationalChecks {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMOOSH_TEST_SCENARIO"] == "unicode"))
    func internationalInput() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        try InternationalTerminal.verify()
    }
}

@MainActor
private final class InternationalTerminal {
    private static let noRange = NSRange(location: NSNotFound, length: 0)
    private let outgoing = OSAllocatedUnfairLock(initialState: Data())
    private let hostViewport = OSAllocatedUnfairLock<InMemoryTerminalViewport?>(initialState: nil)
    private let session: InMemoryTerminalSession
    private let state = SurfaceProbe()
    private let window = ScaleWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
        styleMask: [.titled, .resizable], backing: .buffered, defer: false
    )
    private let terminal = ScriptedInputView(frame: .zero)

    init() {
        let controller = TerminalController { configuration in
            configuration.withWindowPaddingX(10)
            configuration.withWindowPaddingY(8)
        }
        let bytes = outgoing
        let viewport = hostViewport
        session = InMemoryTerminalSession(write: { data in
            bytes.withLock { $0.append(data) }
        }, resize: { size in
            viewport.withLock { $0 = size }
        })
        terminal.controller = controller
        terminal.configuration = TerminalSurfaceOptions(backend: .inMemory(session))
        terminal.delegate = state
        terminal.trackedInputContext = TrackedInputContext(client: terminal)
        window.center()
        window.contentView = HandcraftedFrame(frame: NSRect(origin: .zero, size: window.frame.size), terminal: terminal)
        window.makeFirstResponder(terminal)
    }

    static func verify() throws {
        let fixture = InternationalTerminal()
        defer {
            fixture.window.contentView = nil
            fixture.terminal.trackedInputContext = nil
        }
        try fixture.checkComposition()
        try fixture.checkMixedWidthSelection()
    }

    private func checkComposition() throws {
        try #require(window.firstResponder === terminal)
        let inputContext = try #require(terminal.trackedInputContext)
        let initialCursor = try cursor(after: "\u{1B}[2J\u{1B}[3;5H", reply: "\u{1B}[3;5R")
        try checkCandidate(row: 2, column: 4)
        #expect(initialCursor.isEmpty)

        let preedit = "にほん🙂"
        let selected = NSRange(location: preedit.utf16.count, length: 0)
        let marked = NSRange(location: 0, length: preedit.utf16.count)
        try press("n", keyCode: 45) { terminal in
            terminal.setMarkedText(preedit, selectedRange: selected, replacementRange: Self.noRange)
        }
        #expect(terminal.hasMarkedText())
        #expect(terminal.markedRange() == marked)
        #expect(terminal.selectedRange() == selected)
        #expect(terminal.attributedSubstring(forProposedRange: marked, actualRange: nil)?.string == preedit)
        #expect(try cursor(reply: "\u{1B}[3;5R").isEmpty)

        let candidate = terminal.firstRect(forCharacterRange: selected, actualRange: nil)
        let moveInvalidations = inputContext.invalidations
        let delta = NSPoint(x: 20, y: -16)
        window.setFrameOrigin(NSPoint(x: window.frame.minX + delta.x, y: window.frame.minY + delta.y))
        let moved = terminal.firstRect(forCharacterRange: selected, actualRange: nil)
        #expect(moved == candidate.offsetBy(dx: delta.x, dy: delta.y))
        #expect(inputContext.invalidations > moveInvalidations)

        let resizeInvalidations = inputContext.invalidations
        let size = terminal.frame.size
        terminal.setFrameSize(NSSize(width: size.width + 10, height: size.height))
        #expect(inputContext.invalidations > resizeInvalidations)
        terminal.setFrameSize(size)

        let backingInvalidations = inputContext.invalidations
        terminal.viewDidChangeBackingProperties()
        #expect(inputContext.invalidations > backingInvalidations)
        #expect(terminal.hasMarkedText())
        try checkCandidate(row: 2, column: 4)

        try press("\u{1B}", keyCode: 53) { $0.unmarkText() }
        #expect(!terminal.hasMarkedText())
        #expect(terminal.markedRange() == Self.noRange)
        #expect(try cursor(reply: "\u{1B}[3;5R").isEmpty)

        try press("n", keyCode: 45) { terminal in
            terminal.setMarkedText(preedit, selectedRange: selected, replacementRange: Self.noRange)
        }
        let committed = "日本🙂"
        try press("\r", keyCode: 36) { terminal in
            terminal.insertText(NSAttributedString(string: committed), replacementRange: Self.noRange)
        }
        #expect(!terminal.hasMarkedText())
        #expect(try cursor(reply: "\u{1B}[3;5R") == Data(committed.utf8))
    }

    private func checkMixedWidthSelection() throws {
        let original = try #require(state.surfaceSize)
        let leading = String(repeating: "A", count: Int(original.columns) - 4)
        let line = leading + "漢e\u{301}B🙂界Z"
        _ = try cursor(after: "\u{1B}[2J\u{1B}[H" + line, reply: "\u{1B}[2;6R")
        try checkCandidate(row: 1, column: 5)
        try checkSelection(line, endingAt: TerminalViewportCell(column: 4, row: 1))

        _ = try cursor(after: "\u{1B}[D" + "Q", reply: "\u{1B}[2;6R")
        let edited = String(line.dropLast()) + "Q"
        try checkSelection(edited, endingAt: TerminalViewportCell(column: 4, row: 1))

        let lastColumn = Int(original.columns) + 4
        let cursorColumn = lastColumn + 1
        let initialHeight = CGFloat(original.cellHeightPixels) / window.backingScaleFactor
        let initialScale = window.backingScaleFactor
        window.scale = initialScale == 1 ? 2 : 1
        terminal.viewDidChangeBackingProperties()
        window.setContentSize(NSSize(width: 1120, height: 560))
        try #require(waitUntil {
            self.hostViewport.withLock { Int($0?.columns ?? 0) > cursorColumn }
                && Int(self.state.surfaceSize?.columns ?? 0) > cursorColumn
                && self.terminal.layer?.contentsScale == self.window.backingScaleFactor
        })
        let resized = try #require(state.surfaceSize)
        let backing = window.backingScaleFactor
        #expect(abs(CGFloat(resized.cellHeightPixels) / backing - initialHeight) <= 1)
        #expect(abs(CGFloat(resized.widthPixels) - terminal.bounds.width * backing) <= 1)
        #expect(abs(CGFloat(resized.heightPixels) - terminal.bounds.height * backing) <= 1)

        // Explicitly position the cursor after the reflowed line. A wrap can
        // leave the virtual pending-wrap cursor on the previous row.
        _ = try cursor(after: "\u{1B}[1;\(cursorColumn + 1)H", reply: "\u{1B}[1;\(cursorColumn + 1)R")
        try checkCandidate(row: 0, column: cursorColumn)
        try checkSelection(edited, endingAt: TerminalViewportCell(column: lastColumn, row: 0))

        window.scale = initialScale
        terminal.viewDidChangeBackingProperties()
        try #require(waitUntil {
            self.terminal.layer?.contentsScale == self.window.backingScaleFactor
                && self.state.surfaceSize?.cellHeightPixels == original.cellHeightPixels
        })
        try checkCandidate(row: 0, column: cursorColumn)
        try checkSelection(edited, endingAt: TerminalViewportCell(column: lastColumn, row: 0))
    }

    private func checkCandidate(row: Int, column: Int) throws {
        let metrics = try #require(state.surfaceSize)
        let scale = window.backingScaleFactor
        let cellWidth = CGFloat(metrics.cellWidthPixels) / scale
        let cellHeight = CGFloat(metrics.cellHeightPixels) / scale
        let screenRect = terminal.firstRect(forCharacterRange: terminal.selectedRange(), actualRange: nil)
        let rect = terminal.convert(window.convertFromScreen(screenRect), from: nil)
        let expected = point(column: column, row: row, fraction: 0.5, width: cellWidth, height: cellHeight)
        #expect(abs(rect.minX - expected.x) <= cellWidth * 0.5)
        #expect(abs(rect.minY - (expected.y - cellHeight * 0.5)) <= 1)
        let insideCandidateCell = NSPoint(x: rect.minX + cellWidth * 0.1, y: rect.minY + cellHeight * 0.5)
        #expect(terminal.viewportCell(at: insideCandidateCell) == TerminalViewportCell(column: column, row: row))
    }

    private func checkSelection(_ text: String, endingAt end: TerminalViewportCell) throws {
        let metrics = try #require(state.surfaceSize)
        let width = CGFloat(metrics.cellWidthPixels) / window.backingScaleFactor
        let height = CGFloat(metrics.cellHeightPixels) / window.backingScaleFactor
        let start = point(column: 0, row: 0, fraction: 0.25, width: width, height: height)
        let finish = point(column: end.column, row: end.row, fraction: 0.75, width: width, height: height)
        let outside = point(column: end.column + 1, row: end.row, fraction: 0.5, width: width, height: height)
        let gesture: [(NSEvent.EventType, NSPoint, (NSEvent) -> Void)] = [
            (.leftMouseDown, start, terminal.mouseDown(with:)),
            (.leftMouseDragged, finish, terminal.mouseDragged(with:)),
            (.leftMouseUp, finish, terminal.mouseUp(with:)),
        ]
        for (type, location, deliver) in gesture {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: terminal.convert(location, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            deliver(event)
        }
        #expect(terminal.selectionRegion?.topLeft == TerminalViewportCell(column: 0, row: 0))
        #expect(terminal.selectionRegion?.bottomRight == end)
        #expect(terminal.viewportCell(at: finish) == end)
        #expect(terminal.selectionContains(finish))
        #expect(!terminal.selectionContains(outside))
        #expect(state.surface?.readSelection().map { Data($0.utf8) } == Data(text.utf8))
    }

    private func point(column: Int, row: Int, fraction: CGFloat, width: CGFloat, height: CGFloat) -> NSPoint {
        NSPoint(
            x: 10 + (CGFloat(column) + fraction) * width,
            y: terminal.bounds.height - 8 - (CGFloat(row) + 0.5) * height
        )
    }

    private func press(
        _ characters: String, keyCode: UInt16, interpret: @escaping (ScriptedInputView) -> Void
    ) throws {
        terminal.interpret = interpret
        defer { terminal.interpret = nil }
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: keyCode
        ))
        // The local AppKit event queue sets currentEvent, which Ghostty
        // requires when the input method supplies committed text.
        let app = NSApplication.shared
        app.postEvent(event, atStart: true)
        let queued = try #require(app.nextEvent(matching: .keyDown, until: .distantPast, inMode: .default, dequeue: true))
        try #require(queued.windowNumber == window.windowNumber)
        try #require(queued.keyCode == keyCode && queued.characters == characters)
        window.sendEvent(queued)
    }

    private func cursor(after output: String = "", reply: String) throws -> Data {
        session.receive(Data((output + "\u{1B}[6n").utf8))
        let marker = Data(reply.utf8)
        let replyArrived = waitUntil { self.outgoing.withLock { $0.suffix(marker.count) == marker } }
        let received = outgoing.withLock { String(decoding: $0, as: UTF8.self) }
        try #require(replyArrived, "Expected cursor reply \(reply.debugDescription), received \(received.debugDescription).")
        return outgoing.withLock {
            let input = Data($0.dropLast(marker.count))
            $0.removeAll()
            return input
        }
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() && ContinuousClock.now < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002))
        }
        return condition()
    }

    private final class SurfaceProbe: TerminalSurfaceLifecycleDelegate, TerminalSurfaceGridResizeDelegate {
        weak var surface: TerminalSurface?
        var surfaceSize: TerminalGridMetrics?

        func terminalDidAttachSurface(_ surface: TerminalSurface) { self.surface = surface }
        func terminalDidDetachSurface() { surface = nil }
        func terminalDidResize(_ size: TerminalGridMetrics) { surfaceSize = size }
    }

    private final class TrackedInputContext: NSTextInputContext {
        private(set) var invalidations = 0

        override func invalidateCharacterCoordinates() {
            invalidations += 1
            super.invalidateCharacterCoordinates()
        }
    }

    private final class ScriptedInputView: TerminalInputView {
        var trackedInputContext: TrackedInputContext?

        override var inputContext: NSTextInputContext? {
            trackedInputContext ?? super.inputContext
        }

        var interpret: ((ScriptedInputView) -> Void)?

        override func interpretKeyEvents(_ eventArray: [NSEvent]) {
            interpret?(self)
        }
    }

    private final class ScaleWindow: NSWindow {
        var scale: CGFloat?

        override var backingScaleFactor: CGFloat {
            scale ?? super.backingScaleFactor
        }
    }
}
