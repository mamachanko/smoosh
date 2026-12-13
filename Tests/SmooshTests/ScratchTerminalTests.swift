import AppKit
import Carbon
import GhosttyTerminal
import Testing
@testable import Smoosh

@MainActor
struct ScratchSettingsTests {
    @Test func shortcutSyntaxUsesPhysicalKeysAndRejectsUnsafeInput() throws {
        let shortcut = try ScratchShortcut(" SHIFT + control + F12 ")
        #expect(shortcut.description == "control+shift+f12")
        #expect(shortcut.keyCode == UInt32(kVK_F12))
        #expect(shortcut.modifiers == UInt32(controlKey | shiftKey))
        for value in ["s", "shift+s", "command+space", "control+control+k", "alt+option+k", "control+option+f21",
                      "control+option+", "control+option+q+q"] {
            #expect(throws: PreferencesIssue.self) { try ScratchShortcut(value) }
        }
    }

    @Test func settingsCanOptInRemapRetryAndDisable() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let config = folder.appending(path: "config.toml")
        let original = """
        # keep this file
        [scratch]
        enabled = false # start disabled
        shortcut = 'control+option+shift+space' # chosen keys
        [terminal]
        font-size = 14
        """
        try Data(original.utf8).write(to: config)
        var registrations: [ScratchPreferences] = []
        var unavailable = true
        let store = SettingsStore(url: config, applyScratch: { preferences in
            registrations.append(preferences)
            return preferences.enabled && unavailable ? "Unavailable shortcut" : nil
        })
        let editor = SettingsEditor(store: store)
        #expect(!store.scratch.enabled)
        #expect(registrations.isEmpty)

        editor.scratchEnabled = true
        editor.apply()
        #expect(store.scratch.enabled)
        #expect(store.scratchShortcutError == "Unavailable shortcut")
        #expect(registrations == [store.scratch])
        #expect(SettingsStore(url: config).scratch == store.scratch)

        unavailable = false
        editor.apply()
        #expect(store.scratchShortcutError == nil)
        #expect(registrations == [store.scratch, store.scratch])

        editor.scratchShortcut = "shift+control+F12"
        editor.apply()
        #expect(store.scratch.shortcut == (try ScratchShortcut("control+shift+f12")))
        #expect(registrations.count == 3)

        editor.scratchEnabled = false
        editor.apply()
        #expect(registrations.count == 4)
        #expect(registrations.last?.enabled == false)
        let expected = original.replacingOccurrences(
            of: "'control+option+shift+space'", with: "\"control+shift+f12\""
        )
        #expect(try Data(contentsOf: config) == Data(expected.utf8))

        editor.scratchEnabled = true
        editor.scratchShortcut = "shift+a"
        editor.apply()
        #expect(editor.editError?.contains("at least two modifiers") == true)
        #expect(registrations.count == 4)
        #expect(try Data(contentsOf: config) == Data(expected.utf8))
    }

    @Test func scratchShortcutReloadsFromTOML() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let config = folder.appending(path: "config.toml")
        var registrations: [ScratchPreferences] = []
        let watched = SettingsStore(url: config, applyScratch: {
            registrations.append($0)
            return nil
        })
        #expect(watched.scratch == ScratchPreferences())
        #expect(registrations.isEmpty)
        let shortcut = try ScratchShortcut("control+option+z")
        let enabled = ScratchPreferences(enabled: true, shortcut: shortcut)
        try Data("[scratch]\nenabled = true\nshortcut = 'control+option+z'\n".utf8)
            .write(to: config, options: .atomic)
        try await scratchEventually("TOML enables and remaps the scratch shortcut") {
            watched.scratch == enabled && registrations == [enabled]
        }
        try Data("[scratch]\nenabled = true\nshortcut = 42\n".utf8).write(to: config, options: .atomic)
        try await scratchEventually("An invalid shortcut reports a TOML error") {
            watched.fileError?.contains("scratch.shortcut") == true
        }
        #expect(watched.scratch == enabled)
        #expect(registrations == [enabled])

        let disabled = ScratchPreferences(enabled: false, shortcut: shortcut)
        try Data("[scratch]\nenabled = false\nshortcut = 'control+option+z'\n".utf8)
            .write(to: config, options: .atomic)
        try await scratchEventually("TOML disables the scratch shortcut") {
            watched.scratch == disabled && registrations == [enabled, disabled] && watched.fileError == nil
        }
    }
}

@MainActor
struct ScratchTerminalTests {
    // Ghostty can block when tearing down a command surface before SwiftPM reports.
    private static var retainedWindow: TerminalWindow?

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMOOSH_TEST_SCENARIO"] == "scratch"))
    func scratchPanelKeepsTheShellAndJobAcrossDismissals() async throws {
        let files = FileManager.default
        let fixture = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appending(path: "smoosh-scratch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(
            at: fixture, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? files.removeItem(at: fixture) }
        let nested = fixture.appending(path: "nested")
        try files.createDirectory(at: nested, withIntermediateDirectories: false)
        try Data("""
        cd nested
        scratch_state=retained
        print $$ > original-pid
        print smoosh-scratch-scrollback
        ( while [[ ! -f release ]]; do sleep 0.05; done; print finished > job-result ) &
        job=$!
        print started > ready
        """.utf8).write(to: fixture.appending(path: "prepare"))
        try Data("""
        kill -0 $job && print "$$:$(pwd):$scratch_state" > result
        print release > release
        """.utf8).write(to: nested.appending(path: "resume"))

        let host = try TerminalSessionHost.local(environment: [
            "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin",
            "SMOOSH_SESSION_DIRECTORY": fixture.appending(path: "host").path,
            "HOME": fixture.path, "ZDOTDIR": fixture.path, "HISTFILE": "/dev/null", "SHELL": "/bin/zsh",
        ])
        let hosted = try host.openScratch(workingDirectory: fixture.path)
        defer { _ = try? host.end(hosted.reference) }
        let ordinary = try host.openDefault(workingDirectory: fixture.path)
        defer { _ = try? host.end(ordinary.reference) }
        #expect(hosted.reference != ordinary.reference)
        #expect(try host.openScratch(workingDirectory: nested.path).reference == hosted.reference)

        _ = NSApplication.shared
        let panel = ScratchPanel()
        // Exercise real ordering with an invisible window and leave keyboard focus alone.
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(!panel.canBecomeMain)
        #expect(panel.canBecomeKey)
        let available = NSRect(x: 200, y: 100, width: 800, height: 600)
        panel.place(atTopOf: available)
        #expect(panel.frame.midX == available.midX)
        #expect(panel.frame.maxY == available.maxY)
        panel.updateAnimation()
        #expect(panel.animationBehavior == (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .none : .utilityWindow))

        let controller = TerminalWindow(hostedTerminal: hosted, window: panel)
        Self.retainedWindow = controller
        defer { panel.orderOut(nil) }
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(panel.firstResponder === controller.terminal)
        try await scratchEventually("scratch surface attached") { controller.terminalSurface != nil }
        let surface = try #require(controller.terminalSurface)
        try enter("source prepare", on: controller)
        let ready = nested.appending(path: "ready")
        try await scratchEventually("scratch shell starts its background job") { files.fileExists(atPath: ready.path) }

        for _ in 0 ..< 3 {
            #expect(panel.isVisible)
            panel.performClose(nil)
            #expect(!panel.isVisible)
            #expect(!panel.hasClosed)
            #expect(try host.contains(hosted.reference))
            panel.orderFrontRegardless()
            #expect(panel.firstResponder === controller.terminal)
            #expect(controller.terminalSurface === surface)
        }

        try enter("source resume", on: controller)
        let result = nested.appending(path: "result")
        let jobResult = nested.appending(path: "job-result")
        try await scratchEventually("same shell and background job receive resumed input") {
            files.fileExists(atPath: result.path) && files.fileExists(atPath: jobResult.path)
        }
        let pid = try String(contentsOf: nested.appending(path: "original-pid"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        #expect(try String(contentsOf: result, encoding: .utf8) == "\(pid):\(nested.path):retained\n")
        #expect(try String(contentsOf: jobResult, encoding: .utf8) == "finished\n")
        try await scratchEventually("Ghostty retains the output printed before dismissal") {
            surface.performBindingAction("select_all")
            return surface.readSelection()?.contains("smoosh-scratch-scrollback") == true
        }
        #expect(try host.contains(ordinary.reference))
    }

    private func enter(_ command: String, on controller: TerminalWindow) throws {
        let panel = try #require(controller.window)
        let surface = try #require(controller.terminalSurface)
        try #require(surface.paste(text: command))
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
            keyCode: UInt16(kVK_Return)
        ))
        controller.terminal.keyDown(with: event)
    }
}

@MainActor
private func scratchEventually(_ label: String, _ predicate: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if predicate() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    try #require(Bool(false), "Timed out waiting for \(label)")
}
