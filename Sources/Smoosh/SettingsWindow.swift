import AppKit
import Observation
import SwiftUI

@MainActor
final class SettingsWindow: NSWindowController {
    init(store: SettingsStore) {
        let editor = SettingsEditor(store: store)
        let view = SettingsView(editor: editor)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Smoosh Settings"
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 520, height: 480))
        window.contentMinSize = NSSize(width: 450, height: 390)
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Smoosh windows are created in code")
    }
}

@MainActor
@Observable
final class SettingsEditor {
    let store: SettingsStore
    private(set) var original: TerminalPreferences
    private(set) var editError: String?
    private var originalScratch: ScratchPreferences
    var scratchEnabled: Bool
    var scratchShortcut: String
    var draft: TerminalPreferences
    var fontSize: String
    private let sizeFormat: FloatingPointFormatStyle<Double>

    init(store: SettingsStore, locale: Locale = .current) {
        self.store = store
        sizeFormat = .number.locale(locale)
        original = store.terminal
        originalScratch = store.scratch
        scratchEnabled = store.scratch.enabled
        scratchShortcut = store.scratch.shortcut.description
        draft = store.terminal
        fontSize = store.terminal.fontSize.formatted(sizeFormat)
    }

    var hasChanges: Bool {
        draft != original || fontSize != original.fontSize.formatted(sizeFormat)
            || scratchEnabled != originalScratch.enabled || scratchShortcut != originalScratch.shortcut.description
    }

    func apply() {
        do {
            var next = draft
            next.fontSize = fontSize == original.fontSize.formatted(sizeFormat)
                ? original.fontSize
                : try parsedFontSize()
            let nextScratch = ScratchPreferences(enabled: scratchEnabled, shortcut: try ScratchShortcut(scratchShortcut))
            try store.save(next, replacing: original, scratch: nextScratch, replacingScratch: originalScratch)
            update()
        } catch {
            editError = error.localizedDescription
        }
    }

    private func parsedFontSize() throws -> Double {
        let input = fontSize.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = NSRegularExpression.escapedPattern(for: sizeFormat.locale.decimalSeparator ?? ".")
        let pattern = #"\A\p{Nd}+(?:\#(separator)\p{Nd}+)?\z"#
        guard input.range(of: pattern, options: .regularExpression) != nil,
              let size = try? sizeFormat.parseStrategy.parse(input) else {
            throw PreferencesIssue("Enter a font size from 6 to 72 points.")
        }
        return size
    }

    func update() {
        original = store.terminal
        draft = original
        fontSize = original.fontSize.formatted(sizeFormat)
        originalScratch = store.scratch
        scratchEnabled = originalScratch.enabled
        scratchShortcut = originalScratch.shortcut.description
        editError = nil
    }
}

@MainActor
struct SettingsView: View {
    @Bindable var editor: SettingsEditor

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Font") {
                    TextField("Family", text: $editor.draft.fontFamily)
                    TextField("Size (pt)", text: $editor.fontSize)
                    Toggle("Ligatures", isOn: $editor.draft.ligatures)
                }
                Section("Scratch Terminal") {
                    Toggle("Enable global shortcut", isOn: $editor.scratchEnabled)
                    TextField("Shortcut", text: $editor.scratchShortcut)
                    Text("Use two or more modifiers, for example control+option+shift+space.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Colors") {
                    ForEach(TerminalPreferences.colors, id: \.key) { color in
                        ColorPicker(color.label, selection: colorBinding(for: color.value), supportsOpacity: false)
                    }
                }
            }
            .formStyle(.grouped)

            if let error = editor.store.fileError ?? editor.editError ?? editor.store.scratchShortcutError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(.horizontal)
                    .padding(.bottom, 12)
            }
            Divider()
            HStack {
                Button("Reveal TOML in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([editor.store.url])
                }
                Spacer()
                Button("Apply", action: editor.apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(editor.store.fileError != nil || (!editor.hasChanges && editor.store.scratchShortcutError == nil))
            }
            .padding()
        }
        .onChange(of: editor.store.terminal) { editor.update() }
        .onChange(of: editor.store.scratch) { editor.update() }
    }

    private func colorBinding(for path: WritableKeyPath<TerminalPreferences, String>) -> Binding<Color> {
        Binding {
            let hex = Int(editor.draft[keyPath: path].dropFirst(), radix: 16) ?? 0
            return Color(
                .sRGB,
                red: Double((hex >> 16) & 255) / 255,
                green: Double((hex >> 8) & 255) / 255,
                blue: Double(hex & 255) / 255
            )
        } set: { color in
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            editor.draft[keyPath: path] = String(
                format: "#%02X%02X%02X",
                Int((rgb.redComponent * 255).rounded()),
                Int((rgb.greenComponent * 255).rounded()),
                Int((rgb.blueComponent * 255).rounded())
            )
        }
    }
}
