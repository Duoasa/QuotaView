import CoreGraphics
import CoreText
import Foundation
import OSLog
import SwiftUI

enum AstaSans {
    private static let isWidgetExtension = Bundle.main.bundleURL.pathExtension == "appex"

    private enum Face {
        static let regular = "AstaSans-Regular"
        static let medium = "AstaSans-Medium"
        static let semiBold = "AstaSans-SemiBold"
    }

    static func regular(_ size: CGFloat) -> Font {
        font(Face.regular, size: size, fallbackWeight: .regular)
    }

    static func medium(_ size: CGFloat) -> Font {
        font(Face.medium, size: size, fallbackWeight: .medium)
    }

    static func semiBold(_ size: CGFloat) -> Font {
        font(Face.semiBold, size: size, fallbackWeight: .semibold)
    }

    private static func font(_ name: String, size: CGFloat, fallbackWeight: Font.Weight) -> Font {
        // WidgetKit serializes this font for a separate system renderer. An
        // in-memory CGFont has no source URL for that process to reopen.
        let font = isWidgetExtension
            ? AstaSansFontRegistrar.widgetFont(named: name, size: size)
            : AstaSansFontRegistrar.font(named: name, size: size)
        guard let font else {
            return .system(size: size, weight: fallbackWeight)
        }
        // Keep the exact bundled face, including its file descriptor in widgets.
        return Font(font)
    }
}

enum AstaSansFontRegistrar {
    private static let logger = Logger(subsystem: "com.quotaview.menubar", category: "fonts")

    // Swift's lazy static initialization serializes loading, including early view/font
    // construction. Only successfully decoded and validated faces enter this cache.
    private static let bundledFonts: [String: CTFont] = loadBundledFonts()

    private static let widgetFonts: [String: CTFont] = {
        var fonts: [String: CTFont] = [:]
        for name in ["AstaSans-Regular", "AstaSans-Medium", "AstaSans-SemiBold"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts"),
                  let font = fileBackedFont(at: url, expectedName: name) else {
                logger.error("No archiveable bundled widget font: \(name, privacy: .public); using system font")
                continue
            }
            fonts[name] = font
        }
        return fonts
    }()

    static func widgetFont(named name: String, size: CGFloat) -> CTFont? {
        guard let font = widgetFonts[name] else { return nil }
        return CTFontCreateCopyWithAttributes(font, size, nil, nil)
    }

    // Retain the bundled URL in the descriptor so WidgetKit's renderer can
    // reconstruct the font. Never resolve a same-name user-installed face.
    static func fileBackedFont(at url: URL, expectedName: String) -> CTFont? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first(where: {
                  CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String == expectedName
              }) else { return nil }
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        guard CTFontCopyPostScriptName(font) as String == expectedName,
              let sourceURL = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
              sourceURL.standardizedFileURL == url.standardizedFileURL,
              hasRequiredGlyphs(font) else { return nil }
        return font
    }

    static func registerBundledFonts() {
        _ = bundledFonts
    }

    static func font(named name: String, size: CGFloat) -> CTFont? {
        guard let font = bundledFonts[name] else { return nil }
        return CTFontCreateCopyWithAttributes(font, size, nil, nil)
    }

    private static func loadBundledFonts() -> [String: CTFont] {
        let fontNames = [
            "AstaSans-Regular",
            "AstaSans-Medium",
            "AstaSans-SemiBold"
        ]
        var fonts: [String: CTFont] = [:]

        for fontName in fontNames {
            guard let fontURL = Bundle.main.url(
                forResource: fontName,
                withExtension: "ttf",
                subdirectory: "Fonts"
            ) else {
                logger.error("Missing bundled font: \(fontName, privacy: .public); using system font")
                continue
            }

            // Retain the actual font data. A same-name font installed by the user or
            // a stale Font Manager match must not replace the app's bundled face.
            let data: Data
            do {
                data = try Data(contentsOf: fontURL, options: .mappedIfSafe)
            } catch {
                let error = error as NSError
                logger.error("Cannot read bundled font: \(fontName, privacy: .public), domain=\(error.domain, privacy: .public), code=\(error.code); using system font")
                continue
            }
            guard let provider = CGDataProvider(data: data as CFData),
                  let graphicsFont = CGFont(provider) else {
                logger.error("Cannot decode bundled font: \(fontName, privacy: .public); using system font")
                continue
            }
            let font = CTFontCreateWithGraphicsFont(graphicsFont, 12, nil, nil)
            guard CTFontCopyPostScriptName(font) as String == fontName,
                  hasRequiredGlyphs(font) else {
                logger.error("Invalid face or missing value glyphs: \(fontName, privacy: .public); using system font")
                continue
            }

            // Registration is still needed by consumers such as WidgetKit. A failed
            // name registration does not invalidate the verified, directly loaded face.
            var registrationError: Unmanaged<CFError>?
            let registered = CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &registrationError)
            let error = registrationError?.takeRetainedValue()
            if !registered {
                let domain = error.map { CFErrorGetDomain($0) as String } ?? "unknown"
                let code = error.map { CFErrorGetCode($0) } ?? 0
                logger.warning("Font registration failed: \(fontName, privacy: .public), domain=\(domain, privacy: .public), code=\(code); using validated bundled face directly")
            }
            fonts[fontName] = font
        }
        return fonts
    }

    private static func hasRequiredGlyphs(_ font: CTFont) -> Bool {
        // CJK text uses Core Text's normal cascade. Validate the characters that
        // must come from Asta Sans itself, including the unknown-value placeholder.
        let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz%$.,:+-—".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        return CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
            && glyphs.allSatisfy { $0 != 0 }
    }
}

/// Brand display font (Figtree) used for the QuotaView wordmark and hero lockups.
enum BrandFigtree {
    private static let weightAxisTag = 0x77676874 // 'wght'

    private static let bundledGraphicsFont: CGFont? = {
        guard let url = Bundle.main.url(
            forResource: "Figtree-VariableFont_wght",
            withExtension: "ttf",
            subdirectory: "Fonts"
        ),
              let data = try? Data(contentsOf: url),
              let provider = CGDataProvider(data: data as CFData),
              let cgFont = CGFont(provider) else {
            return nil
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return cgFont
    }()

    static func medium(_ size: CGFloat) -> Font { font(size: size, weightValue: 500, fallback: .medium) }
    static func semiBold(_ size: CGFloat) -> Font { font(size: size, weightValue: 600, fallback: .semibold) }
    static func bold(_ size: CGFloat) -> Font { font(size: size, weightValue: 700, fallback: .bold) }

    private static func font(size: CGFloat, weightValue: Double, fallback: Font.Weight) -> Font {
        if let cgFont = bundledGraphicsFont {
            let attributes: [CFString: Any] = [
                kCTFontVariationAttribute: [weightAxisTag: weightValue]
            ]
            let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
            let ctFont = CTFontCreateWithGraphicsFont(cgFont, size, nil, descriptor)
            return Font(ctFont)
        }
        return .custom("Figtree", size: size).weight(fallback)
    }
}
