import Foundation
import Testing
@testable import Smoosh

@MainActor
struct SettingsTests {
    @Test func localizedFontSizeRequiresACompleteNumber() throws {
        try withConfig("[terminal]\nfont-size = 14\n") { config in
            var applied: [Double] = []
            let store = SettingsStore(url: config) { applied.append($0.fontSize) }
            let editor = SettingsEditor(store: store, locale: Locale(identifier: "de_DE"))
            let original = try Data(contentsOf: config)
            for value in ["22pt", "22 bananas", "22,5 extra", "22.5", "22,5,0"] {
                editor.fontSize = value
                editor.apply()
                #expect(editor.editError?.contains("6 to 72 points") == true)
                #expect(store.terminal.fontSize == 14)
                #expect(try Data(contentsOf: config) == original)
                #expect(applied.isEmpty)
            }
            editor.fontSize = " 22,5 "
            editor.apply()
            #expect(editor.editError == nil)
            #expect(editor.fontSize == "22,5")
            #expect(store.terminal.fontSize == 22.5)
            #expect(applied == [22.5])
            #expect(try String(contentsOf: config, encoding: .utf8) == "[terminal]\nfont-size = 22.5\n")
        }
    }

    @Test func saveChangesOnlyTheRequestedTOMLValues() throws {
        let original = #"""
        # Mon réglage
        [metadata]
        timestamp = 2026-12-13T04:05:06.123456Z # capture time
        notes = """
        [terminal]
        font-size = 44 # text that looks like a setting
        """
        font-size = 44

        [terminal] # font
            font-size  =  14   # in points
        ligatures = true

        [terminal . "colors"]
        'background' = '#101820' # selected background
        foreground = '#abcdef'
        """#.replacingOccurrences(of: "\n", with: "\r\n")
        try withConfig(original) { config in
            let store = SettingsStore(url: config)
            #expect(store.fileError == nil)
            let current = store.terminal
            var next = current
            next.fontSize = 22.5
            next.background = "#241E1A"
            try store.save(next, replacing: current)

            let expected = original
                .replacingOccurrences(of: "14   # in points", with: "22.5   # in points")
                .replacingOccurrences(of: "'#101820' # selected background", with: "\"#241E1A\" # selected background")
            #expect(try Data(contentsOf: config) == Data(expected.utf8))
            #expect(SettingsStore(url: config).terminal == next)
        }
    }

    @Test func absentKeysCanBeAddedWithoutRewritingTheDocument() throws {
        try withConfig("# heading\n[metadata]\nname = 'Clay'") { config in
            let store = SettingsStore(url: config)
            let current = store.terminal
            var next = current
            next.fontSize = 18
            next.ligatures = false
            next.background = "#101820"
            try store.save(next, replacing: current)
            let contents = try String(contentsOf: config, encoding: .utf8)
            #expect(contents.hasPrefix("# heading\n[metadata]\nname = 'Clay'\n"))
            #expect(SettingsStore(url: config).terminal == next)
        }
    }

    @Test func fontSizeCanBeAddedWhenOnlyTheColorsTableExists() throws {
        let source = "[terminal.colors]\nbackground = '#101820' # custom background\n"
        try withConfig(source) { config in
            let store = SettingsStore(url: config)
            let current = store.terminal
            var next = current
            next.fontSize = 18
            try store.save(next, replacing: current)

            let saved = try Data(contentsOf: config)
            #expect(saved == Data((source + "\n[terminal]\nfont-size = 18.0\n").utf8))
            #expect(store.terminal == next)
            #expect(SettingsStore(url: config).terminal == next)
        }
    }

    @Test(arguments: [
        "terminal = { font-family = 'Menlo', font-size = 14 }",
        "terminal = { colors = { background = '#101820' } }",
        "terminal.font-family = 'Menlo'",
        "[terminal]\nfont-family = \"\"\"Menlo\"\"\"\nfont-size = 14",
    ])
    func unsupportedEditsLeaveTheFileAndLiveSettingsIntact(_ source: String) throws {
        try withConfig(source) { config in
            var applied: [TerminalPreferences] = []
            let store = SettingsStore(url: config) { applied.append($0) }
            #expect(store.fileError == nil)
            let original = store.terminal
            let editor = SettingsEditor(store: store)
            editor.draft.fontFamily = "JetBrains Mono"
            editor.fontSize = "18"
            editor.apply()
            #expect(editor.editError?.contains("Edit this setting in TOML") == true)
            #expect(store.terminal == original)
            #expect(applied == [original])
            let persisted = try Data(contentsOf: config)
            #expect(persisted == Data(source.utf8))
        }
    }

    private func withConfig(_ source: String, check: (URL) throws -> Void) throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let config = folder.appending(path: "config.toml")
        try Data(source.utf8).write(to: config)
        try check(config)
    }
}
