import SwiftUI

struct LegendView: View {
    private struct Item: Identifiable {
        let id: String
        let code: String
        let label: String
    }

    private static let items: [Item] = [
        Item(id: "shuddh",  code: "S R G M P D N", label: "Shuddh"),
        Item(id: "komal",   code: "r g d n",       label: "Komal"),
        Item(id: "tivra",   code: "M'",            label: "Tivra Ma"),
        Item(id: "mandra",  code: ".S",            label: "Mandra"),
        Item(id: "taar",    code: "^S",            label: "Taar"),
        Item(id: "sustain", code: "-  s",          label: "Sustain (ऽ)"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SWARA SHORTHAND")
                .font(Theme.ui(9.5, weight: .medium))
                .tracking(2.2)
                .foregroundStyle(Theme.muted)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155, maximum: 220), spacing: 12, alignment: .leading)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(Self.items) { item in
                    HStack(spacing: 6) {
                        Text(item.code)
                            .font(Theme.mono(11))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.codeBg)
                            .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 0.75))
                        Text(item.label)
                            .font(Theme.ui(11))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.legendBg)
        .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 1))
    }
}
