import AppKit
import Darwin
import Testing
@testable import Smoosh

extension TerminalSmokeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMOOSH_TEST_HOSTED"] != "1"))
    func closingDirectTerminalWithSettingsOpenEndsShell() async throws {
        try await checkClosingTerminalWithSettingsOpen(useSessionHost: false)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMOOSH_TEST_HOSTED"] == "1"))
    func closingHostedTerminalWithSettingsOpenPreservesShell() async throws {
        try await checkClosingTerminalWithSettingsOpen(useSessionHost: true)
    }

    private func checkClosingTerminalWithSettingsOpen(useSessionHost: Bool) async throws {
        let session = try await TerminalInteractionSession(useSessionHost: useSessionHost)
        defer { session.close() }
        try session.enter("echo $$ > shell-pid")
        let pid = try #require(pid_t(waitForFile("shell-pid", in: session.directory)))
        try #require(pid > 1 && kill(pid, 0) == 0)

        let app = SmooshApplication(settingsURL: session.directory.appending(path: "config.toml"))
        app.showSettings(nil)
        let settings = try #require(NSApplication.shared.windows.first { $0.title == "Smoosh Settings" && $0.isVisible })
        defer { settings.close() }

        session.window.performClose(nil)
        #expect(!session.window.isVisible)
        try await session.wait("terminal surface release") { session.controller.terminalSurface == nil }
        if useSessionHost {
            #expect(kill(pid, 0) == 0)
        } else {
            try await session.wait("direct shell exit") {
                kill(pid, 0) == -1 && errno == ESRCH
            }
        }
        #expect(settings.isVisible)
    }
}
