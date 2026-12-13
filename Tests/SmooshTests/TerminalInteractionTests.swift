import AppKit
import GhosttyTerminal
import Testing
@testable import Smoosh

@MainActor
extension TerminalSmokeTests {
    @Test func searchesLiveScrollbackAndClearsItWithoutLosingPromptInput() async throws {
        let session = try await TerminalInteractionSession()
        defer { session.close() }
        try session.write("""
        printf 'amethyst:old one\\n'
        for line in {1..95}; do printf 'log line %s\\n' "$line"; done
        printf 'AMETHYST:OLD two\\n'
        for line in {96..190}; do printf 'log line %s\\n' "$line"; done
        stty size > original-grid
        echo ready > log-ready
        for attempt in {1..300}; do
            [[ -f release-log ]] && break
            if [[ ! -f resized && "$(stty size)" != "$(<original-grid)" ]]; then
                echo changed > resized
            fi
            sleep 0.02
        done
        printf 'amethyst:old arriving\\n'
        for line in {191..300}; do printf 'incoming log line %s\\n' "$line"; done
        echo done > log-done
        """, to: "log.zsh")
        try session.enter("source log.zsh")
        try await session.wait("initial log") { session.exists("log-ready") }

        let pane = session.controller.pane
        let find = pane.findBar
        let fullHeight = session.terminal.frame.height
        try session.key("f", code: 3, modifiers: .command)
        try #require(!find.isHidden)
        #expect(session.terminal.frame.height == fullHeight - TerminalFindBar.height)
        #expect(find.queryField.currentEditor() === session.window.firstResponder)
        try await session.wait("the PTY grid fits below the find bar") { session.exists("resized") }
        try session.typeFindQuery("amethyst:old")
        try await session.wait("two matches in scrollback") { find.total == 2 }
        try session.typeFindQuery("AMETHYST:OLD")
        #expect(find.total == 2)
        try session.write("go", to: "release-log")
        try await session.wait("new output added to active search") { find.total == 3 && session.exists("log-done") }
        try session.key("\r", code: 36)
        try await session.wait("first match") { find.selected != nil }
        let first = try #require(find.selected)
        try session.key("g", code: 5, modifiers: .command)
        try await session.wait("next match") { find.selected != nil && find.selected != first }
        try session.key("G", code: 5, modifiers: [.command, .shift])
        try await session.wait("previous match") { find.selected == first }

        try session.typeFindQuery("amethyst:absent")
        try await session.wait("no results for a replacement query") { find.total == 0 }
        try session.typeFindQuery("amethyst:old")
        try await session.wait("original query finds all three results again") { find.total == 3 }
        try session.key("\u{1B}", code: 53)
        #expect(find.isHidden)
        #expect(session.terminal.frame.height == fullHeight)
        try #require(session.window.firstResponder === session.terminal)

        try #require(session.terminal.paste(text: "print -r -- still-editing > prompt-input"))
        try session.key("K", code: 40, modifiers: [.command, .shift])
        try session.key("\r", code: 36)
        try await session.wait("the pending shell edit executes after clear") { session.exists("prompt-input") }
        #expect(try session.read("prompt-input") == "still-editing\n")
        try session.key("f", code: 3, modifiers: .command)
        try await session.wait("cleared history no longer matches") { find.total == 0 }
    }

    @Test func copiesSoftWrapsAndOpensAnExplicitLink() async throws {
        try await checkCopyAndLink(useSessionHost: false)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMOOSH_TEST_HOSTED"] == "1"))
    func hostedTerminalCopiesSoftWrapsAndOpensAnExplicitLink() async throws {
        try await checkCopyAndLink(useSessionHost: true)
    }

    private func checkCopyAndLink(useSessionHost: Bool) async throws {
        let session = try await TerminalInteractionSession(useSessionHost: useSessionHost)
        defer { session.close() }
        try session.enter("stty size > grid")
        try await session.wait("terminal grid") { session.exists("grid") }
        let columns = try #require(Int(session.read("grid").split(whereSeparator: \.isWhitespace).last ?? ""))
        let text = String(repeating: "abcde", count: columns / 5 + 2) + "-tail"
        try session.write("""
        printf '\\033[2J\\033[H%s\\n' '\(text)'
        echo ready > text-ready
        """, to: "text.zsh")
        try session.enter("source text.zsh")
        try await session.wait("wrapped terminal text") { session.exists("text-ready") }

        let surface = try #require(session.terminal.attachedSurface)
        try await session.wait("wrapped text reaches the terminal grid") {
            surface.readCells(0...(text.count - 1), columns: columns, viewport: true)?.text == text
        }
        let start = try session.point(row: 0, column: 0, fraction: 0.25)
        let end = try session.point(row: 1, column: text.count - columns - 1, fraction: 0.75)
        try session.mouse(.leftMouseDown, at: start)
        try session.mouse(.leftMouseDragged, at: end)
        try session.mouse(.leftMouseUp, at: end)
        try session.key("c", code: 8, modifiers: .command)
        #expect(session.pasteboard.string(forType: .string) == text)

        let link = try #require(URL(string: "https://example.com/smoosh"))
        var opened: [URL] = []
        session.controller.openWebLink = { opened.append($0) }
        try session.write("""
        printf '\\033[2J\\033[H\\033]8;;https://example.com/smoosh\\033\\\\link\\033]8;;\\033\\\\\\n'
        echo ready > link-ready
        """, to: "link.zsh")
        try session.enter("source link.zsh")
        try await session.wait("explicit hyperlink") { session.exists("link-ready") }

        try await session.wait("link reaches the terminal grid") {
            surface.readCells(0...3, columns: columns, viewport: true)?.text == "link"
        }
        let hyperlink = try session.point(row: 0, column: 1)
        try session.mouse(.leftMouseDown, at: hyperlink)
        try session.mouse(.leftMouseUp, at: hyperlink)
        #expect(opened.isEmpty)
        try session.mouse(.mouseMoved, at: session.point(row: 4, column: 8), modifiers: .command)
        try session.mouse(.mouseMoved, at: hyperlink, modifiers: .command)
        try session.mouse(.leftMouseDown, at: hyperlink, modifiers: .command)
        try session.mouse(.leftMouseUp, at: hyperlink, modifiers: .command)
        try await session.wait("explicit Command-click opens URL") { !opened.isEmpty }
        #expect(opened == [link])
    }
}
