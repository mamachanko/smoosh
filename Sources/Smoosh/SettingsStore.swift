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
    private(set) var fileError: String?
    @ObservationIgnored private var lastRead: Data?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    private let apply: (TerminalPreferences) throws -> Void

    init(url: URL = defaultURL, apply: @escaping (TerminalPreferences) throws -> Void = { _ in }) {
        self.url = url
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
        reload()
        if let fileError {
            throw PreferencesIssue(fileError)
        }
        guard original == terminal else {
            throw PreferencesIssue("Settings changed on disk. Review the current values before applying edits.")
        }
        let next = try proposed.validated()
        guard next != terminal, let lastRead else { return }
        let root = try readDocument(lastRead)
        let data = try Self.contents(of: next, in: root)
        try apply(next)
        do {
            let target = url.resolvingSymlinksInPath()
            guard try Data(contentsOf: target) == lastRead else {
                throw PreferencesIssue("Settings changed on disk. Review the current values before applying edits.")
            }
            try data.write(to: target, options: .atomic)
        } catch {
            try apply(terminal)
            if let conflict = error as? PreferencesIssue {
                reload()
                throw conflict
            }
            throw PreferencesIssue("Could not save \(url.lastPathComponent). Check that the file and its folder are writable. \(error.localizedDescription)")
        }
        self.lastRead = data
        terminal = next
    }

    private func reload(createIfMissing: Bool = false) {
        do {
            let data = try readFile(createIfMissing: createIfMissing)
            guard data != lastRead else { return }
            lastRead = data
            let root = try readDocument(data)
            let next = try Self.preferences(in: root).validated()
            if next != terminal {
                try apply(next)
                terminal = next
            }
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
            let data = try Self.contents(of: TerminalPreferences(), in: [:])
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

    private static func table(_ key: String, in parent: Table, path: String) throws -> Table? {
        guard let value = parent[key] else { return nil }
        guard case .table(let table) = value else {
            throw PreferencesIssue("Use a TOML table for \(path), for example [\(path)].")
        }
        return table
    }

    private static func contents(of settings: TerminalPreferences, in original: Table) throws -> Data {
        var root = original
        var terminal = try table("terminal", in: root, path: "terminal") ?? [:]
        var colors = try table("colors", in: terminal, path: "terminal.colors") ?? [:]
        terminal["font-family"] = .string(settings.fontFamily)
        terminal["font-size"] = .float(settings.fontSize)
        terminal["ligatures"] = .boolean(settings.ligatures)
        for color in TerminalPreferences.colors {
            colors[color.key] = .string(settings[keyPath: color.value])
        }
        terminal["colors"] = .table(colors)
        root["terminal"] = .table(terminal)
        let encoder = TOMLEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(root)
    }
}
