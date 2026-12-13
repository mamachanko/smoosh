import AppKit
import Testing

@MainActor
extension TerminalSmokeTests {
    @Test func bracketedPasteIsOneEditAndOrdinaryPasteRequiresConfirmation() async throws {
        let session = try await TerminalInteractionSession()
        defer { session.close() }

        try session.write("""
        bindkey -e
        smoosh_capture() {
            print -rn -- "$BUFFER" > bracketed-buffer
            zle undo
            print -rn -- "$BUFFER" > undone-buffer
            BUFFER=
        }
        zle -N smoosh_capture
        bindkey '^X^P' smoosh_capture
        print -r -- ready > bracketed-ready
        """, to: "capture.zsh")
        try session.enter("source capture.zsh")
        try await session.wait("bracketed prompt") { session.exists("bracketed-ready") }

        let bracketed = """
        print accidental > unintended-first
        print accidental > unintended-second
        """
        session.pasteboard.clearContents()
        try #require(session.pasteboard.setString(bracketed, forType: .string))
        try session.key("v", code: 9, modifiers: .command)
        #expect(session.window.attachedSheet == nil)
        try session.key("x", code: 7, modifiers: .control)
        try session.key("p", code: 35, modifiers: .control)
        try await session.wait("ZLE captures the pasted edit and undo") { session.exists("undone-buffer") }
        #expect(try session.read("bracketed-buffer") == bracketed)
        #expect(try session.read("undone-buffer").isEmpty)
        #expect(!session.exists("unintended-first"))
        #expect(!session.exists("unintended-second"))

        try session.enter("unset zle_bracketed_paste; print -r -- ready > ordinary-ready")
        try await session.wait("ordinary prompt") { session.exists("ordinary-ready") }
        let ordinary = "print first > ordinary-first\nprint second > ordinary-second\n"
        session.pasteboard.clearContents()
        try #require(session.pasteboard.setString(ordinary, forType: .string))
        try session.key("v", code: 9, modifiers: .command)
        try await session.wait("ordinary paste confirmation") { session.window.attachedSheet != nil }
        #expect(!session.exists("ordinary-first"))
        #expect(!session.exists("ordinary-second"))
        let cancelSheet = try #require(session.window.attachedSheet)
        session.window.endSheet(cancelSheet, returnCode: .alertFirstButtonReturn)
        try await session.wait("cancelled sheet closes") { session.window.attachedSheet == nil }
        try session.enter("print -r -- ready > after-cancel")
        try await session.wait("ordinary shell still working after cancel") { session.exists("after-cancel") }
        #expect(!session.exists("ordinary-first"))
        #expect(!session.exists("ordinary-second"))

        try session.key("v", code: 9, modifiers: .command)
        try await session.wait("second ordinary paste confirmation") { session.window.attachedSheet != nil }
        let pasteSheet = try #require(session.window.attachedSheet)
        session.window.endSheet(pasteSheet, returnCode: .alertSecondButtonReturn)
        try await session.wait("both ordinary lines delivered after consent") { session.exists("ordinary-second") }
        #expect(try session.read("ordinary-first") == "first\n")
        #expect(try session.read("ordinary-second") == "second\n")
    }
}
