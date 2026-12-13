import AppKit
import GhosttyTerminal

/// AppKit edit commands for a single surface. The field editor still handles its own clipboard.
@MainActor
final class TerminalInteractionView: TerminalInputView {
    weak var attachedSurface: TerminalSurface?
    var pasteboard: NSPasteboard = .general

    override func copySelectedTextToPasteboard() -> Bool {
        guard let text = attachedSurface?.readSelection() else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    override func paste(_ sender: Any?) {
        if pasteboard.name == .general, pasteboard.availableType(from: [.fileURL, .URL]) != nil {
            // Ghostty handles Finder files as shell-escaped paths.
            super.paste(sender)
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            pasteWithProtection(text: text)
        }
    }

    static func configure(_ configuration: inout TerminalConfiguration.Builder) {
        // AppKit routes these shortcuts to the terminal or the find field.
        for key in ["super+c", "super+v", "super+f", "super+g", "super+shift+g", "super+shift+k"] {
            configuration.withCustom("keybind", "\(key)=unbind")
        }
        configuration.withCustom("clipboard-write", "deny")
        configuration.withCustom("clipboard-paste-protection", "true")
        configuration.withCustom("clipboard-paste-bracketed-safe", "true")
        configuration.withCustom("search-background", "#61534B")
        configuration.withCustom("search-foreground", "#F3E9D2")
        configuration.withCustom("search-selected-background", "#B77255")
        configuration.withCustom("search-selected-foreground", "#211F1D")
    }
}
