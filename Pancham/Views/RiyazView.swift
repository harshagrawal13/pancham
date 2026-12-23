import SwiftUI

/// The practice screen: alankars on the sitar in Teentaal, or the tanpura alone with the vocal tuner.
struct RiyazView: View {
    let tuner: TunerEngine
    let playback: PlaybackEngine
    let onClose: () -> Void

    private enum Tab: String, CaseIterable {
        case alankars = "Alankars"
        case tanpura = "Tanpura"
    }

    @AppStorage("riyazTab") private var tab = Tab.alankars

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Riyaz")
                    .font(Theme.display(22, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Picker("Practice", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)

                Button {
                    playback.stop()
                    tuner.end()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .padding(7)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Close (Esc)")
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 10)
            .background(Theme.paper)
            Rectangle().fill(Theme.ruleFaint).frame(height: 1)

            switch tab {
            case .alankars: AlankarView(playback: playback)
            case .tanpura:  TanpuraView(tuner: tuner)
            }
        }
        .background(Theme.canvas)
    }
}
