import SwiftUI
import AppKit
import os

/// Colour and type tokens. Every colour has a day and a night value and follows the Mac's appearance.
enum Theme {
    /// The only sizes of text. The notation and the bols are drawings, and scale with their page instead.
    enum TextSize: CGFloat {
        case label = 13, body = 15, heading = 20, title = 28, display = 40, score = 64
    }

    static let bg       = Color(day: 0xFAF9F5, night: 0x141413)
    static let side     = Color(day: 0xF3F1E9, night: 0x1B1B19)
    static let selected = Color(day: 0xE6E2D5, night: 0x2C2C28)
    /// The tile of the current choice, and the well it stands in.
    static let raised   = Color(day: 0xFFFFFF, night: 0x3A3A35)
    static let well     = Color(day: 0xEBE8DE, night: 0x21211F)
    static let line     = Color(day: 0xE3E0D5, night: 0x33322E)
    static let ink      = Color(day: 0x141413, night: 0xF0EEE6)
    static let soft     = Color(day: 0x625F59, night: 0xA3A098)
    /// The lines of a song that isn't being sung just now.
    static let faded    = Color(day: 0xAAA69B, night: 0x5D5B54)
    /// The edge of something to write in or drag along. It stands out from the page by 3 to 1.
    static let track    = Color(day: 0x8C887D, night: 0x6E6B64)
    static let accent   = Color(day: 0xA84526, night: 0xE07B54)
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

    private enum Family: Hashable {
        case sans           // San Francisco, for everything that is read or pressed
        case serif          // New York, for titles and scores
        case devanagari
    }

    private struct FontKey: Hashable {
        let family: Family
        let size: CGFloat
        let weight: CGFloat
    }

    private static let fontCache = OSAllocatedUnfairLock<[FontKey: Font]>(initialState: [:])

    private static func font(_ family: Family, _ size: CGFloat, _ weight: NSFont.Weight) -> Font {
        let key = FontKey(family: family, size: size, weight: weight.rawValue)
        return fontCache.withLock { cache in
            if let known = cache[key] { return known }
            let system = NSFont.systemFont(ofSize: size, weight: weight)
            let descriptor = switch family {
            case .sans: system.fontDescriptor
            case .serif: system.fontDescriptor.withDesign(.serif)
            case .devanagari:
                NSFontDescriptor(fontAttributes: [.family: "Noto Serif Devanagari", .traits: [NSFontDescriptor.TraitKey.weight: weight]])
            }
            let font = Font(descriptor.flatMap { NSFont(descriptor: $0, size: size) } ?? system)
            cache[key] = font
            return font
        }
    }

    static func devanagari(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        font(.devanagari, size, weight)
    }

    static func serif(_ size: TextSize, weight: NSFont.Weight = .regular) -> Font {
        font(.serif, size.rawValue, weight)
    }

    /// For what is drawn as large as its page allows.
    static func serif(scaled size: CGFloat) -> Font {
        font(.serif, size, .regular)
    }

    /// For titles and words, which may be in either script.
    static func serif(for text: String, _ size: TextSize) -> Font {
        text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } ? devanagari(size.rawValue) : serif(size)
    }

    static func ui(_ size: TextSize, weight: NSFont.Weight = .regular) -> Font {
        font(.sans, size.rawValue, weight)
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
                .font(Theme.ui(.body, weight: isOn ? .medium : .regular))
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

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.ui(.body, weight: .medium))
                .foregroundStyle(isEnabled ? Theme.bg : Theme.soft)
                .padding(.horizontal, 20)
                .frame(height: 36)
                .background(isEnabled ? Theme.ink.opacity(hovering ? 0.84 : 1) : Theme.well, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressedStyle())
        .onHover { hovering = $0 }
    }
}

/// Draws the label as it is, a little fainter while it is pressed. A disabled button says so in its own colours.
struct PressedStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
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
    /// Text of more than one line, with room between the lines and never cut short.
    func paragraph() -> some View {
        lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }

    /// A text field drawn as a line to write on.
    func ruledField(isFocused: Bool = false) -> some View {
        textFieldStyle(.plain)
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) {
                Rectangle().fill(isFocused ? Theme.accent : Theme.track).frame(height: 1)
            }
    }
}
