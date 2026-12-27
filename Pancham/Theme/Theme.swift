import SwiftUI
import os
#if os(iOS)
import UIKit
typealias PlatformFont = UIFont
private typealias FontDescriptor = UIFontDescriptor
#else
import AppKit
typealias PlatformFont = NSFont
private typealias FontDescriptor = NSFontDescriptor
#endif

/// Colour and type tokens. Every colour has a day and a night value and follows the system's appearance.
enum Theme {
    /// The only sizes of text. The notation and the bols are drawings, and scale with their page instead.
    enum TextSize: CGFloat {
        #if os(iOS)
        case label = 13, body = 16, heading = 20, title = 28, display = 34, score = 64
        #else
        case label = 13, body = 15, heading = 20, title = 28, display = 40, score = 64
        #endif
    }

    static let bg       = Color(day: 0xFAF9F5, night: 0x141413)
    static let side     = Color(day: 0xF3F1E9, night: 0x1B1B19)
    static let selected = Color(day: 0xE6E2D5, night: 0x2C2C28)
    /// The tile of the current choice, and the well it stands in.
    static let raised   = Color(day: 0xFFFFFF, night: 0x3A3A35)
    static let well     = Color(day: 0xEBE8DE, night: 0x21211F)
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

    /// The space beside a page.
    static let margin: CGFloat = Device.isPhone ? 20 : 48
    /// The least height of anything to press: a fingertip is larger than a pointer.
    static let touch: CGFloat = Device.isPhone ? 44 : 32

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

    private static func font(_ family: Family, _ size: CGFloat, _ weight: PlatformFont.Weight) -> Font {
        let key = FontKey(family: family, size: size, weight: weight.rawValue)
        return fontCache.withLock { cache in
            if let known = cache[key] { return known }
            let system = PlatformFont.systemFont(ofSize: size, weight: weight)
            let descriptor: FontDescriptor? = switch family {
            case .sans: system.fontDescriptor
            case .serif: system.fontDescriptor.withDesign(.serif)
            case .devanagari:
                FontDescriptor(fontAttributes: [.family: "Noto Serif Devanagari", .traits: [FontDescriptor.TraitKey.weight: weight]])
            }
            let chosen: PlatformFont = descriptor.flatMap { PlatformFont(descriptor: $0, size: size) } ?? system
            let font = Font(chosen as CTFont)
            cache[key] = font
            return font
        }
    }

    static func devanagari(_ size: CGFloat, weight: PlatformFont.Weight = .regular) -> Font {
        font(.devanagari, size, weight)
    }

    static func serif(_ size: TextSize, weight: PlatformFont.Weight = .regular) -> Font {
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

    static func ui(_ size: TextSize, weight: PlatformFont.Weight = .regular) -> Font {
        font(.sans, size.rawValue, weight)
    }
}

extension Color {
    init(day: UInt32, night: UInt32) {
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
        #endif
    }
}

/// Side by side in a window, one under the other on a phone.
struct Columns<Content: View>: View {
    var alignment = VerticalAlignment.top
    let spacing: CGFloat
    var phoneAlignment = HorizontalAlignment.leading
    var phoneSpacing: CGFloat = 28
    @ViewBuilder let content: Content

    var body: some View {
        if Device.isPhone {
            VStack(alignment: phoneAlignment, spacing: phoneSpacing) { content }
        } else {
            HStack(alignment: alignment, spacing: spacing) { content }
        }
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
                .frame(minHeight: Theme.touch)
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
                .font(Theme.ui(.body, weight: .medium))
                .foregroundStyle(Theme.bg)
                .padding(.horizontal, 20)
                .frame(height: Device.isPhone ? 46 : 36)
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
                .frame(width: Device.isPhone ? 44 : 28, height: Theme.touch)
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
    /// The fixed size of a sheet on the Mac. A phone's sheet has a size already.
    @ViewBuilder
    func sheetSize(width: CGFloat, height: CGFloat) -> some View {
        if Device.isPhone { self } else { frame(width: width, height: height) }
    }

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
