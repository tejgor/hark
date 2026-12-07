import SwiftUI
import CoreText

/// Hark's bundled typefaces: Plus Jakarta Sans for interface text and Fraunces
/// (with its softness axis turned up) for headings and transcripts. Both are
/// variable fonts shipped in `Resources/Fonts` (SIL Open Font License).
///
/// `register()` runs first thing in `HarkMain.main()`. If the fonts can't be
/// found or registered, every helper falls back to the matching system font.
enum HarkFonts {
    static let sansFamily = "Plus Jakarta Sans"
    static let serifFamily = "Fraunces"

    /// True once the bundled fonts are registered with the process.
    private(set) static nonisolated(unsafe) var isAvailable = false

    static func register() {
        guard !isAvailable else { return }
        let urls = fontURLs()
        guard !urls.isEmpty else {
            NSLog("Hark: bundled fonts not found; using system fonts")
            return
        }
        var ok = true
        for url in urls {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                // Already registered (e.g. a second call) is fine; anything else is not.
                let cfError = error?.takeRetainedValue()
                let code = cfError.map { CFErrorGetCode($0) } ?? 0
                if code != CTFontManagerError.alreadyRegistered.rawValue {
                    NSLog("Hark: could not register \(url.lastPathComponent): \(String(describing: cfError))")
                    ok = false
                }
            }
        }
        isAvailable = ok
    }

    /// Interface text in Plus Jakarta Sans. A later `.weight(_:)` still works.
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        guard isAvailable else { return .system(size: size, weight: weight) }
        return Font.custom(sansFamily, fixedSize: size).weight(weight)
    }

    /// Headings and transcripts in soft Fraunces (SOFT 100, WONK off, optical
    /// size matched to the point size).
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        guard isAvailable else { return .system(size: size, weight: weight, design: .serif) }
        let axes: [NSNumber: NSNumber] = [
            axis("wght"): NSNumber(value: Double(weightValue(weight))),
            axis("opsz"): NSNumber(value: Double(min(max(size, 9), 144))),
            axis("SOFT"): 100,
            axis("WONK"): 0,
        ]
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: serifFamily,
            kCTFontVariationAttribute: axes,
        ] as CFDictionary)
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    // MARK: Private

    private static func fontURLs() -> [URL] {
        HarkResources.bundle?.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
    }

    private static func axis(_ tag: String) -> NSNumber {
        NSNumber(value: tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }

    private static func weightValue(_ weight: Font.Weight) -> Int {
        switch weight {
        case .ultraLight: 200
        case .thin: 100
        case .light: 300
        case .medium: 500
        case .semibold: 600
        case .bold: 700
        case .heavy: 800
        case .black: 900
        default: 400
        }
    }
}
