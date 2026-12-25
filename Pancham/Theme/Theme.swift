import SwiftUI
import AppKit
import os

/// Colour and type tokens. Every colour has a day and a night value and follows the Mac's appearance.
enum Theme {
    static let bg       = Color(day: 0xFAF9F5, night: 0x141413)
    static let side     = Color(day: 0xF3F1E9, night: 0x1B1B19)
    static let selected = Color(day: 0xE6E2D5, night: 0x2C2C28)
    static let line     = Color(day: 0xE3E0D5, night: 0x33322E)
    static let ink      = Color(day: 0x141413, night: 0xF0EEE6)
    static let soft     = Color(day: 0x6B6963, night: 0xA3A098)
    /// The lines of a song that isn't being sung just now.
    static let faded    = Color(day: 0xAAA69B, night: 0x5D5B54)
    static let accent   = Color(day: 0xB8502F, night: 0xE07B54)
    /// The disc behind the matra being played.
    static let disc     = Color(day: 0xF2D9CD, night: 0x5A3022)
    static let good     = Color(day: 0x2E7D4F, night: 0x6FBF8F)
    /// Away from the accent, which is close to red itself.
    static let bad      = Color(day: 0xC21F3A, night: 0xFF6B7D)

    // The ruled table
    static let rule     = Color(day: 0x4A4844, night: 0x77746C)
    static let thin     = Color(day: 0xDEDACD, night: 0x35342F)
    static let swaras   = Color(day: 0xFFFEFB, night: 0x191917)
    static let words    = Color(day: 0xF4F1E8, night: 0x1F1F1C)

    private struct FontKey: Hashable {
        let family: String?         // nil is the system serif, New York
        let size: CGFloat
        let weight: CGFloat
    }

    private static let fontCache = OSAllocatedUnfairLock<[FontKey: Font]>(initialState: [:])

    private static func font(_ family: String?, _ size: CGFloat, _ weight: NSFont.Weight) -> Font {
        let key = FontKey(family: family, size: size, weight: weight.rawValue)
        return fontCache.withLock { cache in
            if let known = cache[key] { return known }
            let system = NSFont.systemFont(ofSize: size, weight: weight)
            let descriptor = family.map {
                NSFontDescriptor(fontAttributes: [.family: $0, .traits: [NSFontDescriptor.TraitKey.weight: weight]])
            } ?? system.fontDescriptor.withDesign(.serif)
            let font = Font(descriptor.flatMap { NSFont(descriptor: $0, size: size) } ?? system)
            cache[key] = font
            return font
        }
    }

    static func devanagari(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        font("Noto Serif Devanagari", size, weight)
    }

    static func serif(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        font(nil, size, weight)
    }

    /// For titles and words, which may be in either script.
    static func serif(for text: String, _ size: CGFloat) -> Font {
        text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } ? devanagari(size) : serif(size)
    }

    static func ui(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        font("IBM Plex Sans", size, weight)
    }
}

extension Color {
    init(day: UInt32, night: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// A button that is only its word. It darkens under the pointer, and stays dark while it is the current choice.
struct WordButton: View {
    let title: String
    var isOn = false
    var onColor = Theme.ink
    let action: () -> Void

    @State private var hovering = false

    init(_ title: String, isOn: Bool = false, onColor: Color = Theme.ink, action: @escaping () -> Void) {
        self.title = title
        self.isOn = isOn
        self.onColor = onColor
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.ui(14, weight: isOn ? .medium : .regular))
                .foregroundStyle(isOn ? onColor : hovering ? Theme.ink : Theme.soft)
                .fixedSize()
                .frame(minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The one filled button of a page.
struct SolidButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.ui(14, weight: .medium))
                .foregroundStyle(Theme.bg)
                .padding(.horizontal, 22)
                .frame(height: 40)
                .background(Theme.ink, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The three dots that open a menu.
struct MoreMenu<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        Menu { content } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.soft)
                .frame(width: 28, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(label)
        .accessibilityLabel(label)
    }
}

extension View {
    /// A text field drawn as a line to write on.
    func ruledField(isFocused: Bool = false) -> some View {
        textFieldStyle(.plain)
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) {
                Rectangle().fill(isFocused ? Theme.accent : Theme.line).frame(height: 1)
            }
    }
}
