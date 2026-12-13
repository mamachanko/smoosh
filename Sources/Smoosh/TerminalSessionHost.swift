import Darwin
import Foundation
import GhosttyTerminal

struct TerminalSessionReference: Codable, Equatable, Sendable {
    let id: UUID

    init(id: UUID = UUID()) {
        self.id = id
    }

    fileprivate var name: String { "smoosh-\(id.uuidString.lowercased())" }
    fileprivate var target: String { "=\(name)" }
}

struct HostedTerminal: Sendable {
    let host: TerminalSessionHost
    let reference: TerminalSessionReference
    var replacedMissingSession = false

    var options: TerminalSurfaceOptions { host.surfaceOptions(for: reference) }
}

struct TerminalSessionHost: Sendable {
    private let executable: String
    private let directory: URL
    private let environment: [String: String]

    private var socket: String { directory.appendingPathComponent("s").path }

    static func local(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> Self {
        let paths = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        guard let executable = paths.filter({ $0.hasPrefix("/") }).map({ "\($0)/tmux" })
            .first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw HostError.tmuxRequired
        }

        let directory = if let path = environment["SMOOSH_SESSION_DIRECTORY"], path.hasPrefix("/") {
            URL(fileURLWithPath: path, isDirectory: true)
        } else {
            FileManager.default.temporaryDirectory.appendingPathComponent("smoosh", isDirectory: true)
        }
        return try Self(executable: executable, directory: directory, environment: environment)
    }

    init(
        executable: String,
        directory: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws {
        self.executable = executable
        self.directory = directory
        self.environment = environment

        guard socket.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            throw HostError.socketPathTooLong
        }
        if mkdir(directory.path, 0o700) != 0 && errno != EEXIST {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var metadata = stat()
        guard lstat(directory.path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFDIR,
              metadata.st_uid == geteuid(), metadata.st_mode & 0o077 == 0 else {
            throw HostError.directoryNotPrivate
        }
    }

    func openDefault(workingDirectory: String) throws -> HostedTerminal {
        try openRemembered("default-session", workingDirectory: workingDirectory)
    }

    func openScratch(workingDirectory: String) throws -> HostedTerminal {
        try openRemembered("scratch-session", workingDirectory: workingDirectory)
    }

    private func openRemembered(_ recordName: String, workingDirectory: String) throws -> HostedTerminal {
        let lock = open(directory.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(lock) }
        while flock(lock, LOCK_EX) != 0 {
            guard errno == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }

        let referenceFile = directory.appendingPathComponent(recordName)
        let saved: Data?
        do {
            saved = try Data(contentsOf: referenceFile)
        } catch CocoaError.fileReadNoSuchFile {
            saved = nil
        }
        let record = saved.flatMap { try? JSONDecoder().decode(RememberedSession.self, from: $0) }
        if let record, record.registered, let terminal = try attachment(for: record.reference) {
            return terminal
        }

        let pending = record.flatMap { $0.registered ? nil : $0 }
        let reference = pending?.reference ?? TerminalSessionReference()
        let replacedMissingSession = pending?.replacedMissingSession ?? (saved != nil)
        if pending == nil {
            try RememberedSession(reference: reference, registered: false, replacedMissingSession: replacedMissingSession)
                .write(to: referenceFile)
        }
        // A crash can leave tmux finishing a pending launch after the file lock
        // is released. Reconcile only an unpublished reference in that case.
        let pendingAttachment = try pending.flatMap { try attachment(for: $0.reference) }
        if pendingAttachment == nil {
            do {
                try start(reference, workingDirectory: workingDirectory, command: [loginShell, "-l"], environment: [:])
            } catch {
                guard try attachment(for: reference) != nil else { throw error }
            }
        }
        try RememberedSession(reference: reference, registered: true, replacedMissingSession: replacedMissingSession)
            .write(to: referenceFile)
        return HostedTerminal(host: self, reference: reference, replacedMissingSession: replacedMissingSession)
    }

    private struct RememberedSession: Codable {
        let reference: TerminalSessionReference
        let registered: Bool
        let replacedMissingSession: Bool

        func write(to url: URL) throws {
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
        }
    }

    func create(
        workingDirectory: String,
        command: [String],
        environment: [String: String] = [:]
    ) throws -> HostedTerminal {
        let reference = TerminalSessionReference()
        try start(reference, workingDirectory: workingDirectory, command: command, environment: environment)
        return HostedTerminal(host: self, reference: reference)
    }

    func attachment(for reference: TerminalSessionReference) throws -> HostedTerminal? {
        try contains(reference) ? HostedTerminal(host: self, reference: reference) : nil
    }

    func contains(_ reference: TerminalSessionReference) throws -> Bool {
        let result = try run(["has-session", "-t", reference.target])
        if result.status == 0 { return true }
        if result.sessionMissing { return false }
        throw HostError.tmuxFailed(result.output)
    }

    @discardableResult
    func end(_ reference: TerminalSessionReference) throws -> Bool {
        let result = try run(["kill-session", "-t", reference.target])
        if result.status == 0 { return true }
        if result.sessionMissing { return false }
        throw HostError.tmuxFailed(result.output)
    }

    fileprivate func surfaceOptions(for reference: TerminalSessionReference) -> TerminalSurfaceOptions {
        // Leave mouse gestures to Ghostty when the hosted program has not enabled mouse reporting.
        let arguments = [
            "/usr/bin/env", "-u", "TMUX", "-u", "TMUX_PANE", executable,
            "-S", socket, "-f", "/dev/null", "-T", "RGB,extkeys,hyperlinks",
            "attach-session", "-t", reference.target, ";", "set-option", "mouse", "off",
        ]
        return TerminalSurfaceOptions(
            command: arguments.map(Self.shellQuoted).joined(separator: " "),
            waitAfterCommand: false
        )
    }

    private func start(
        _ reference: TerminalSessionReference,
        workingDirectory: String,
        command: [String],
        environment: [String: String]
    ) throws {
        let variables = environment.sorted(by: { $0.key < $1.key }).flatMap { ["-e", "\($0.key)=\($0.value)"] }
        // tmux expands formats in -c. Doubling each # preserves literal path names.
        let escapedDirectory = workingDirectory.replacingOccurrences(of: "#", with: "##")
        let result = try run([
            "set-option", "-g", "status", "off", ";",
            "set-option", "-g", "prefix", "None", ";",
            "set-option", "-g", "prefix2", "None", ";",
            "set-option", "-g", "default-terminal", "tmux-256color", ";",
            "set-option", "-g", "history-limit", "10000", ";",
            "set-option", "-g", "window-size", "latest", ";",
            "set-option", "-g", "focus-events", "on", ";",
            "set-option", "-s", "escape-time", "0", ";",
            "set-option", "-s", "extended-keys", "on", ";",
            "set-option", "-s", "terminal-overrides", "xterm-ghostty:smcup@:rmcup@", ";",
            "set-option", "-s", "set-clipboard", "off", ";",
            "new-session", "-d", "-s", reference.name, "-c", escapedDirectory,
        ] + variables + ["--", "/usr/bin/env", "-u", "TMUX", "-u", "TMUX_PANE"] + command)
        guard result.status == 0 else { throw HostError.tmuxFailed(result.output) }
    }

    private struct Result {
        let status: Int32
        let output: String

        var sessionMissing: Bool {
            // tmux uses exit status 1 for both a missing target and connection errors.
            status == 1 && (output.hasPrefix("can't find session:")
                || output.hasPrefix("no server running on ")
                || output.hasSuffix("(No such file or directory)")
                || output.hasSuffix("(Connection refused)"))
        }
    }

    private func run(_ arguments: [String]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-S", socket, "-f", "/dev/null"] + arguments
        var environment = self.environment
        environment.removeValue(forKey: "TMUX")
        environment.removeValue(forKey: "TMUX_PANE")
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus,
                      output: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var loginShell: String {
        let configured = environment["SHELL"]
            ?? getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) }
        if let configured, configured.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: configured) {
            return configured
        }
        return "/bin/zsh"
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    enum HostError: LocalizedError {
        case tmuxRequired
        case socketPathTooLong
        case directoryNotPrivate
        case tmuxFailed(String)

        var errorDescription: String? {
            switch self {
            case .tmuxRequired: "Install tmux to keep terminal sessions alive when Smoosh closes."
            case .socketPathTooLong: "The terminal session socket path is too long."
            case .directoryNotPrivate: "The terminal session directory must be private to your user account."
            case let .tmuxFailed(message): "The terminal session host failed. \(message)"
            }
        }
    }
}
