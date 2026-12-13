import AppKit
import GhosttyTerminal
import HandcraftedAssets

struct TerminalPreferences: Equatable {
    static let fontSizeRange = 6.0 ... 72.0

    var fontFamily = "JetBrains Mono"
    var fontSize = 14.0
    var ligatures = true
    var background = "#211F1D"
    var foreground = "#F3E9D2"
    var cursor = "#FF7043"
    var selectionBackground = "#FF7043"
    var selectionForeground = "#211F1D"

    @MainActor static let colors: [(key: String, label: String, value: WritableKeyPath<Self, String>)] = [
        ("background", "Background", \.background),
        ("foreground", "Text", \.foreground),
        ("cursor", "Cursor", \.cursor),
        ("selection-background", "Selection background", \.selectionBackground),
        ("selection-foreground", "Selected text", \.selectionForeground),
    ]

    @MainActor
    func validated() throws -> Self {
        var result = self
        result.fontFamily = fontFamily.trimmingCharacters(in: .whitespaces)
        let bundled = HandcraftedAssets.terminalFontFamily
        guard result.fontFamily == bundled || NSFontManager.shared.availableFontFamilies.contains(result.fontFamily) else {
            throw PreferencesIssue("Set terminal.font-family to the name of an installed font family, such as JetBrains Mono or Menlo.")
        }
        guard Self.fontSizeRange.contains(fontSize) else {
            throw PreferencesIssue("Set terminal.font-size to a number from 6 to 72 points.")
        }

        for color in Self.colors {
            let value = self[keyPath: color.value]
            let hex = value.utf8
            guard hex.count == 7, hex.first == 35, hex.dropFirst().allSatisfy({
                (48 ... 57).contains($0) || (65 ... 70).contains($0) || (97 ... 102).contains($0)
            }) else {
                throw PreferencesIssue("Set terminal.colors.\(color.key) to a quoted six-digit hex color, such as \"#FF7043\".")
            }
            result[keyPath: color.value] = value.uppercased()
        }
        return result
    }

    @MainActor
    static func makeController() -> TerminalController {
        _ = HandcraftedAssets.terminalFontFamily
        let baseline = TerminalConfiguration(startingFrom: .default) { configuration in
            configuration.withCustom("shell-integration", "none")
            configuration.withCustom("keybind", "super+q=unbind")
            configuration.withCustom("keybind", "super+,=unbind")
            TerminalInteractionView.configure(&configuration)
            configuration.withWindowPaddingX(10)
            configuration.withWindowPaddingY(8)
            let handcrafted = [
                "#211F1D", "#EF767A", "#B8D88A", "#F6CB65", "#91BCE4", "#C4A7E7", "#7DD5CF", "#F3E9D2",
                "#817870", "#EF767A", "#B8D88A", "#F6CB65", "#91BCE4", "#C4A7E7", "#7DD5CF", "#F5F5F5",
            ]
            for (index, color) in handcrafted.enumerated() {
                configuration.withPalette(index, color: color)
            }
        }
        return TerminalController(
            configSource: .generated(baseline.rendered),
            theme: TerminalTheme(light: .init(), dark: .init()),
            terminalConfiguration: Self().configuration
        )
    }

    @MainActor
    func apply(to controller: TerminalController) throws {
        let next = configuration
        guard next != controller.terminalConfiguration else { return }
        guard controller.setTerminalConfiguration(next) else {
            throw PreferencesIssue(controller.lastConfigurationIssue ?? "The terminal could not apply these settings.")
        }
    }

    private var configuration: TerminalConfiguration {
        TerminalConfiguration {
            $0.withFontFamily(fontFamily)
            $0.withFontSize(Float(fontSize))
            if !ligatures {
                $0.withCustom("font-feature", "-calt, -liga, -dlig")
            }
            $0.withBackground(background)
            $0.withForeground(foreground)
            $0.withCursorColor(cursor)
            $0.withSelectionBackground(selectionBackground)
            $0.withSelectionForeground(selectionForeground)
        }
    }
}

struct PreferencesIssue: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}
