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

    /// The height of the title bar over this one. There is none in full screen.
    @State private var titleBar: CGFloat = 0
    private let margin: CGFloat = 10

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                PanchamLogo(height: 26)
                Text(Edition.name).font(Theme.serif(.heading)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                menu
            }
            Choices(options: Mode.allCases, chosen: mode, width: 112, name: \.name, onChoose: onMode) {
                $0.purpose + " (⌘\(Mode.allCases.firstIndex(of: $0)! + 1))"
            }
        }
        .padding(.leading, 24)
        .padding(.trailing, 20)
        .padding(.top, max(0, margin - titleBar))
        .padding(.bottom, margin)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { titleBar = $0 }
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

/// A few choices side by side, of which one is always on. It stands on its own raised tile.
struct Choices<Option: Hashable>: View {
    let options: [Option]
    let chosen: Option
    let width: CGFloat
    let name: (Option) -> String
    let onChoose: (Option) -> Void
    var help: (Option) -> String = { _ in "" }

    @State private var pointed: Option?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isOn = option == chosen
                Button { onChoose(option) } label: {
                    Text(name(option))
                        .font(Theme.ui(.body, weight: isOn ? .medium : .regular))
                        .foregroundStyle(isOn || option == pointed ? Theme.ink : Theme.soft)
                        .frame(width: width, height: 30)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 7).fill(Theme.raised).shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { pointed = option } else if pointed == option { pointed = nil } }
                .help(help(option))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: 10))
    }
}
