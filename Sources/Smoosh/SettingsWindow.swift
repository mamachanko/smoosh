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
    var draft: TerminalPreferences
    var fontSize: String

    init(store: SettingsStore) {
        self.store = store
        original = store.terminal
        draft = store.terminal
        fontSize = store.terminal.fontSize.formatted()
    }

    var hasChanges: Bool {
        draft != original || fontSize != original.fontSize.formatted()
    }

    func apply() {
        do {
            guard let size = try? FloatingPointFormatStyle<Double>.number.parseStrategy.parse(fontSize) else {
                throw PreferencesIssue("Enter a font size from 6 to 72 points.")
            }
            var next = draft
            next.fontSize = size
            try store.save(next, replacing: original)
            update(from: store.terminal)
        } catch {
            editError = error.localizedDescription
        }
    }

    func update(from terminal: TerminalPreferences) {
        original = terminal
        draft = terminal
        fontSize = terminal.fontSize.formatted()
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
                Section("Colors") {
                    ForEach(TerminalPreferences.colors, id: \.key) { color in
                        ColorPicker(color.label, selection: colorBinding(for: color.value), supportsOpacity: false)
                    }
                }
            }
            .formStyle(.grouped)

            if let error = editor.store.fileError ?? editor.editError {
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
                    .disabled(!editor.hasChanges || editor.store.fileError != nil)
            }
            .padding()
        }
        .onChange(of: editor.store.terminal) { _, terminal in
            editor.update(from: terminal)
        }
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
