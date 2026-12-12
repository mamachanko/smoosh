import AppKit
import CoreText

@MainActor
public enum HandcraftedAssets {
    // The packaged app embeds the SwiftPM bundle in Contents/Resources.
    private static let bundle = Bundle.main.url(forResource: "Smoosh_HandcraftedAssets", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? .module

    public static func image(_ name: String) -> NSImage? {
        bundle.url(forResource: name, withExtension: "png", subdirectory: "artwork").flatMap(NSImage.init(contentsOf:))
    }

    public static let terminalFontFamily: String? = {
        guard let url = bundle.url(forResource: "JetBrainsMono-Regular", withExtension: "ttf", subdirectory: "fonts") else { return nil }
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            || NSFont(name: "JetBrainsMono-Regular", size: 14) != nil {
            return "JetBrains Mono"
        }
        return nil
    }()
}
