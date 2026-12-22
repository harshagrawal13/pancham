import SwiftUI
import AppKit
import os

/// Archival manuscript palette and typography tokens, with thread-safe font caching.
enum Theme {
    static let canvas    = Color(hex: 0xE8E2D3)
    static let paper     = Color(hex: 0xF4EFE6)
    static let ink       = Color(hex: 0x2B1A1F)
    static let muted     = Color(hex: 0x7A6A6F)
    static let ruleFaint = Color(hex: 0xC8BBB8)
    static let gridBg    = Color(hex: 0xFBF8F0)
    static let gridRule  = Color(hex: 0xD4C8C3)
    static let taalBg    = Color(hex: 0xECE4D5)
    static let lyricBg   = Color(hex: 0xF0E9DC)
    static let sidebar   = Color(hex: 0x2B1A1F)
    static let accent    = Color(hex: 0x7A3A3F)
    static let danger    = Color(hex: 0x8A3A3A)
    static let legendBg  = Color(hex: 0xECE4D5)
    static let codeBg    = Color(hex: 0xFBF8F0)

    enum Fonts {
        static let devanagari    = "Noto Serif Devanagari"
        static let display       = "EB Garamond"
        static let displayItalic = "EB Garamond Italic"
        static let ui            = "IBM Plex Sans"
    }

    private struct FontKey: Hashable {
        let name: String
        let size: CGFloat
        let weightRaw: CGFloat
        let italic: Bool
    }

    private static let fontCacheLock = OSAllocatedUnfairLock<[FontKey: Font]>(initialState: [:])

    private static func cachedFont(
        name: String,
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        italic: Bool = false
    ) -> Font {
        let key = FontKey(name: name, size: size, weightRaw: weight.rawValue, italic: italic)
        return fontCacheLock.withLock { cache in
            if let existing = cache[key] { return existing }
            var traits: [NSFontDescriptor.TraitKey: Any] = [.weight: weight]
            if italic { traits[.slant] = 1.0 }
            let desc = NSFontDescriptor(fontAttributes: [
                .family: name,
                .traits: traits,
            ])
            let ns = NSFont(descriptor: desc, size: size)
                ?? NSFont(name: name, size: size)
                ?? NSFont.systemFont(ofSize: size, weight: weight)
            let swiftUIFont = Font(ns)
            cache[key] = swiftUIFont
            return swiftUIFont
        }
    }

    static func devanagari(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        cachedFont(name: Fonts.devanagari, size: size, weight: weight)
    }

    static func display(_ size: CGFloat, weight: NSFont.Weight = .regular, italic: Bool = false) -> Font {
        cachedFont(name: Fonts.display, size: size, weight: weight, italic: italic)
    }

    static func ui(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        cachedFont(name: Fonts.ui, size: size, weight: weight)
    }

    static func mono(_ size: CGFloat) -> Font {
        .system(size: size, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            red:   Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8)  & 0xFF) / 255.0,
            blue:  Double(hex         & 0xFF) / 255.0,
            opacity: opacity
        )
    }
}

struct PaperTopRule: View {
    var body: some View {
        VStack(spacing: 1) {
            Rectangle().fill(Theme.ink).frame(height: 1)
            Rectangle().fill(Theme.ink).frame(height: 1)
        }
    }
}
