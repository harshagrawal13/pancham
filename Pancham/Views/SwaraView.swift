import SwiftUI

struct SwaraView: View {
    let token: SwaraToken
    var fontSize: CGFloat = 17
    var color: Color = Theme.ink

    var body: some View {
        ZStack {
            Text(token.glyph)
                .font(Theme.devanagari(fontSize))
                .foregroundStyle(token.isSustain ? color.opacity(0.45) : color)
                .underline(token.isKomal, color: color)

            if token.isTaar {
                Circle()
                    .fill(color)
                    .frame(width: max(2.5, fontSize * 0.15), height: max(2.5, fontSize * 0.15))
                    .offset(y: -fontSize * 0.68)
            }

            if token.isMandra {
                Circle()
                    .fill(color)
                    .frame(width: max(2.5, fontSize * 0.15), height: max(2.5, fontSize * 0.15))
                    .offset(y: fontSize * 0.66)
            }

            if token.isTivra {
                Rectangle()
                    .fill(color)
                    .frame(width: max(1.2, fontSize * 0.06), height: max(5, fontSize * 0.34))
                    .offset(y: -fontSize * 0.68)
            }
        }
        .fixedSize()
    }
}

/// The swaras of one matra. Several share its width.
struct MatraView: View {
    let text: String
    let size: CGFloat
    let width: CGFloat
    var color: Color = Theme.ink

    var body: some View {
        let tokens = SwaraParser.parse(cell: text)
        let scale: CGFloat = [1, 1, 0.75, 0.64, 0.54][min(4, tokens.count)]
        let fitted = min(size * scale, width / (1.12 * CGFloat(max(1, tokens.count))))
        HStack(spacing: 1) {
            ForEach(tokens) { SwaraView(token: $0, fontSize: fitted, color: color) }
        }
        .lineLimit(1)
    }
}
