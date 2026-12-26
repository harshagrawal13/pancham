import SwiftUI

/// What Pancham is open for. Each mode shows only what it needs.
enum Mode: String, CaseIterable, Identifiable {
    case tanpura, riyaz, songs

    var id: Self { self }
    var name: String { rawValue.capitalized }

    var purpose: String {
        switch self {
        case .tanpura: "The tanpura, alone or with the tabla"
        case .riyaz: "Alankars, and how your sessions went"
        case .songs: "Write your songs and practise them"
        }
    }

    /// The mode Pancham was last in, where it opens again.
    static var last: Mode? {
        get { UserDefaults.standard.string(forKey: "mode").flatMap(Mode.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: "mode") }
    }
}

/// The modes, along the top of the window. The menu is the same in all of them.
struct ModeBar<Menu: View>: View {
    let mode: Mode
    let onMode: (Mode) -> Void
    @ViewBuilder let menu: Menu

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                PanchamLogo(height: 28)
                Text("Pancham").font(Theme.serif(18, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                menu
            }
            Choices(options: Mode.allCases, chosen: mode, font: Theme.serif(17), width: 118, name: \.name, onChoose: onMode) {
                $0.purpose + " (⌘\(Mode.allCases.firstIndex(of: $0)! + 1))"
            }
        }
        .padding(.leading, 24)
        .padding(.trailing, 20)
        .padding(.bottom, 10)
        .background(Theme.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .background {
            ForEach(Array(Mode.allCases.enumerated()), id: \.element) { index, mode in
                Button("") { onMode(mode) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A few choices side by side in one capsule, of which one is always on.
struct Choices<Option: Hashable>: View {
    let options: [Option]
    let chosen: Option
    var font = Theme.ui(14)
    let width: CGFloat
    let name: (Option) -> String
    let onChoose: (Option) -> Void
    var help: (Option) -> String = { _ in "" }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isOn = option == chosen
                Button { onChoose(option) } label: {
                    Text(name(option))
                        .font(font)
                        .foregroundStyle(isOn ? Theme.bg : Theme.soft)
                        .frame(width: width, height: 34)
                        .background(isOn ? Theme.ink : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(help(option))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.side, in: Capsule())
        .overlay { Capsule().strokeBorder(Theme.line, lineWidth: 1) }
    }
}
