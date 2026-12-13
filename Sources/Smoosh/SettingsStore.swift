import Foundation
import Observation
import TOML

@MainActor
@Observable
final class SettingsStore {
    private typealias Table = [String: TOMLValue]

    static var defaultURL: URL {
        if let path = ProcessInfo.processInfo.environment["SMOOSH_CONFIG_FILE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Smoosh/config.toml")
    }

    let url: URL
    private(set) var terminal = TerminalPreferences()
    private(set) var scratch = ScratchPreferences()
    private(set) var scratchShortcutError: String?
    private(set) var fileError: String?
    @ObservationIgnored private var lastRead: Data?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    private let apply: (TerminalPreferences) throws -> Void
    private let applyScratch: (ScratchPreferences) -> String?

    init(
        url: URL = defaultURL,
        apply: @escaping (TerminalPreferences) throws -> Void = { _ in },
        applyScratch: @escaping (ScratchPreferences) -> String? = { _ in nil }
    ) {
        self.url = url
        self.applyScratch = applyScratch
        self.apply = apply
        reload(createIfMissing: true)
        watchTask = Task { [weak self] in
            // Poll the path so in-place edits, atomic saves and file replacement use the same path.
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(100))
                } catch {
                    return
                }
                guard let self else { return }
                self.reload()
            }
        }
    }

    isolated deinit {
        watchTask?.cancel()
    }

    func save(_ proposed: TerminalPreferences, replacing original: TerminalPreferences) throws {
        try save(proposed, replacing: original, scratch: scratch, replacingScratch: scratch)
    }

    func save(
        _ proposed: TerminalPreferences, replacing original: TerminalPreferences,
        scratch nextScratch: ScratchPreferences, replacingScratch originalScratch: ScratchPreferences
    ) throws {
        reload()
        if let fileError {
            throw PreferencesIssue(fileError)
        }
        guard original == terminal, originalScratch == scratch else {
            throw PreferencesIssue("Settings changed on disk. Review the current values before applying edits.")
        }
        let next = try proposed.validated()
        guard next != terminal || nextScratch != scratch else {
            if scratchShortcutError != nil { scratchShortcutError = applyScratch(scratch) }
            return
        }
        guard let lastRead else { return }
        let root = try readDocument(lastRead)
        let data = try updatedContents(from: lastRead, root: root, next: next, scratch: nextScratch)
        if next != terminal { try apply(next) }
        do {
            let target = url.resolvingSymlinksInPath()
            guard try Data(contentsOf: target) == lastRead else {
                throw PreferencesIssue("Settings changed on disk. Review the current values before applying edits.")
            }
            try data.write(to: target, options: .atomic)
        } catch {
            if next != terminal { try apply(terminal) }
            if let conflict = error as? PreferencesIssue {
                reload()
                throw conflict
            }
            throw PreferencesIssue("Could not save \(url.lastPathComponent). Check that the file and its folder are writable. \(error.localizedDescription)")
        }
        self.lastRead = data
        terminal = next
        updateScratch(nextScratch)
    }

    private func updateScratch(_ next: ScratchPreferences) {
        guard next != scratch else { return }
        scratchShortcutError = applyScratch(next)
        scratch = next
    }

    private func reload(createIfMissing: Bool = false) {
        do {
            let data = try readFile(createIfMissing: createIfMissing)
            guard data != lastRead else { return }
            lastRead = data
            let root = try readDocument(data)
            let next = try Self.preferences(in: root).validated()
            let nextScratch = try Self.scratchPreferences(in: root)
            if next != terminal {
                try apply(next)
                terminal = next
            }
            updateScratch(nextScratch)
            fileError = nil
        } catch {
            fileError = error.localizedDescription
        }
    }

    private func readFile(createIfMissing: Bool) throws -> Data {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile && createIfMissing {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try Self.defaultContents()
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return data
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                return try Data(contentsOf: url)
            }
        } catch {
            lastRead = nil
            throw PreferencesIssue("Could not read \(url.lastPathComponent). Check that the file exists and is readable. \(error.localizedDescription)")
        }
    }

    private func readDocument(_ data: Data) throws -> Table {
        do {
            return try TOMLDecoder().decode(Table.self, from: data)
        } catch let error as TOMLDecodingError {
            throw PreferencesIssue("Fix \(url.lastPathComponent). \(error.description)")
        }
    }

    private static func preferences(in root: Table) throws -> TerminalPreferences {
        var settings = TerminalPreferences()
        guard let terminal = try table("terminal", in: root, path: "terminal") else { return settings }

        if let value = terminal["font-family"] {
            guard case .string(let family) = value else {
                throw PreferencesIssue("Set terminal.font-family to a quoted font family name.")
            }
            settings.fontFamily = family
        }
        if let value = terminal["font-size"] {
            switch value {
            case .float(let size): settings.fontSize = size
            case .integer(let size): settings.fontSize = Double(size)
            default: throw PreferencesIssue("Set terminal.font-size to a number from 6 to 72 points.")
            }
        }
        if let value = terminal["ligatures"] {
            guard case .boolean(let ligatures) = value else {
                throw PreferencesIssue("Set terminal.ligatures to true or false.")
            }
            settings.ligatures = ligatures
        }
        if let colors = try table("colors", in: terminal, path: "terminal.colors") {
            for color in TerminalPreferences.colors {
                if let value = colors[color.key] {
                    guard case .string(let text) = value else {
                        throw PreferencesIssue("Set terminal.colors.\(color.key) to a quoted hex color.")
                    }
                    settings[keyPath: color.value] = text
                }
            }
        }
        return settings
    }

    private static func scratchPreferences(in root: Table) throws -> ScratchPreferences {
        var settings = ScratchPreferences()
        guard let scratch = try table("scratch", in: root, path: "scratch") else { return settings }
        if let value = scratch["enabled"] {
            guard case .boolean(let enabled) = value else {
                throw PreferencesIssue("Set scratch.enabled to true or false.")
            }
            settings.enabled = enabled
        }
        if let value = scratch["shortcut"] {
            guard case .string(let shortcut) = value else {
                throw PreferencesIssue("Set scratch.shortcut to a quoted key combination.")
            }
            settings.shortcut = try ScratchShortcut(shortcut)
        }
        return settings
    }

    private static func table(_ key: String, in parent: Table, path: String) throws -> Table? {
        guard let value = parent[key] else { return nil }
        guard case .table(let table) = value else {
            throw PreferencesIssue("Use a TOML table for \(path), for example [\(path)].")
        }
        return table
    }

    private func updatedContents(
        from data: Data, root: Table, next: TerminalPreferences, scratch nextScratch: ScratchPreferences
    ) throws -> Data {
        var source = SettingsSource(data: data, root: root)
        if next.fontFamily != terminal.fontFamily {
            try source.set("font-family", in: .terminal, to: .string(next.fontFamily))
        }
        if next.fontSize != terminal.fontSize {
            try source.set("font-size", in: .terminal, to: .float(next.fontSize))
        }
        if next.ligatures != terminal.ligatures {
            try source.set("ligatures", in: .terminal, to: .boolean(next.ligatures))
        }
        for color in TerminalPreferences.colors where next[keyPath: color.value] != terminal[keyPath: color.value] {
            try source.set(color.key, in: .colors, to: .string(next[keyPath: color.value]))
        }
        if nextScratch.enabled != scratch.enabled {
            try source.set("enabled", in: .scratch, to: .boolean(nextScratch.enabled))
        }
        if nextScratch.shortcut != scratch.shortcut {
            try source.set("shortcut", in: .scratch, to: .string(nextScratch.shortcut.description))
        }
        let updated = Data(source.text.utf8)
        guard let decoded = try? readDocument(updated),
              try Self.preferences(in: decoded).validated() == next,
              try Self.scratchPreferences(in: decoded) == nextScratch else {
            throw SettingsSource.unsupportedLayout
        }
        return updated
    }

    private static func defaultContents() throws -> Data {
        let settings = TerminalPreferences()
        let scratch = ScratchPreferences()
        var colors: Table = [:]
        for color in TerminalPreferences.colors {
            colors[color.key] = .string(settings[keyPath: color.value])
        }
        let root: Table = [
            "scratch": .table([
                "enabled": .boolean(scratch.enabled),
                "shortcut": .string(scratch.shortcut.description),
            ]),
            "terminal": .table([
                "font-family": .string(settings.fontFamily),
                "font-size": .float(settings.fontSize),
                "ligatures": .boolean(settings.ligatures),
                "colors": .table(colors),
            ]),
        ]
        let encoder = TOMLEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(root)
    }
}

private struct SettingsSource {
    typealias Table = [String: TOMLValue]

    enum Section: String {
        case terminal
        case colors = "terminal.colors"
        case scratch

        func table(in root: Table) -> Table? {
            if self == .scratch, case .table(let scratch) = root["scratch"] { return scratch }
            guard self != .scratch, case .table(let terminal) = root["terminal"] else { return nil }
            if self == .terminal { return terminal }
            guard case .table(let colors) = terminal["colors"] else { return nil }
            return colors
        }
    }

    static var unsupportedLayout: PreferencesIssue {
        PreferencesIssue("Edit this setting in TOML or move it to its own line under [terminal], [terminal.colors] or [scratch] before applying in the panel.")
    }

    private(set) var text: String
    private let root: Table
    private let newline: String

    init(data: Data, root: Table) {
        text = String(decoding: data, as: UTF8.self)
        self.root = root
        newline = text.contains("\r\n") ? "\r\n" : "\n"
    }

    mutating func set(_ key: String, in section: Section, to value: TOMLValue) throws {
        let assignment = try TOMLEncoder().encodeToString([key: value]).trimmingCharacters(in: .newlines)
        if section.table(in: root)?[key] != nil {
            guard let storedValue = valueRange(for: key, in: section),
                  let equals = assignment.firstIndex(of: "=") else {
                throw Self.unsupportedLayout
            }
            let renderedValue = assignment[assignment.index(after: equals)...].drop(while: { $0 == " " })
            text.replaceSubrange(storedValue, with: renderedValue)
        } else if let end = headerEnd(in: section) {
            let separator = text[..<end].utf8.last == 10 ? "" : newline
            text.insert(contentsOf: separator + assignment + newline, at: end)
        } else {
            if !text.isEmpty {
                if text.utf8.last != 10 { text += newline }
                text += newline
            }
            text += "[\(section.rawValue)]" + newline + assignment + newline
        }
    }

    private func valueRange(for key: String, in section: Section) -> Range<String.Index>? {
        let name = Self.keyPattern(key)
        let value = #""(?:[^"\\\r\n]|\\[^\r\n])*"|'[^'\r\n]*'|[^"'# \t\r\n]+"#
        let pattern = #"(?:\A|(?<=\n))[ \t]*\#(name)[ \t]*=[ \t]*(\#(value))[ \t]*(?:#[^\r\n]*)?(?=\r?\n|\z)"#
        for match in matches(pattern) {
            if let line = Range(match.range, in: text), isInSection(section, at: line.lowerBound) {
                return Range(match.range(at: 1), in: text)
            }
        }
        return nil
    }

    private func headerEnd(in section: Section) -> String.Index? {
        let name = section.rawValue.split(separator: ".").map { Self.keyPattern(String($0)) }
            .joined(separator: #"[ \t]*\.[ \t]*"#)
        let pattern = #"(?:\A|(?<=\n))[ \t]*\[[ \t]*\#(name)[ \t]*\][ \t]*(?:#[^\r\n]*)?(?:\r?\n|\z)"#
        for match in matches(pattern) {
            if let line = Range(match.range, in: text), isInSection(section, at: line.upperBound) {
                return line.upperBound
            }
        }
        return nil
    }

    private func matches(_ pattern: String) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func keyPattern(_ key: String) -> String {
        #"(?:\#(key)|"\#(key)"|'\#(key)')"#
    }

    private func isInSection(_ section: Section, at index: String.Index) -> Bool {
        // A lookalike line inside a multiline value leaves the prefix incomplete.
        // A temporary key lets the TOML decoder identify the actual enclosing table.
        let marker = "smoosh-edit-check-\(UUID().uuidString)"
        var prefix = String(text[..<index])
        if !prefix.isEmpty && prefix.utf8.last != 10 { prefix += newline }
        prefix += "\(marker) = true"
        guard let probed = try? TOMLDecoder().decode(Table.self, from: prefix) else { return false }
        return section.table(in: probed)?[marker] == .boolean(true)
    }
}
