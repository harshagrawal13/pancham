import SwiftUI

struct SwaraView: View {
    let token: SwaraToken
    var fontSize: CGFloat = 17
    var color: Color = Theme.ink

    var body: some View {
        ZStack {
            Text(token.glyph)
                .font(Theme.devanagari(fontSize))
                .foregroundStyle(token.isSustain ? color.opacity(0.55) : color)
                .underline(token.isKomal, color: color)

            if token.isTaar {
                Circle()
                    .fill(color)
                    .frame(width: max(2.5, fontSize * 0.16), height: max(2.5, fontSize * 0.16))
                    .offset(y: -fontSize * 0.68)
            }

            if token.isMandra {
                Circle()
                    .fill(color)
                    .frame(width: max(2.5, fontSize * 0.16), height: max(2.5, fontSize * 0.16))
                    .offset(y: fontSize * 0.66)
            }

            if token.isTivra {
                Rectangle()
                    .fill(color)
                    .frame(width: 1.2, height: max(5, fontSize * 0.34))
                    .offset(y: -fontSize * 0.68)
            }
        }
        .fixedSize()
    }
}

struct RenderedCell: View {
    let text: String
    var baseSize: CGFloat = 17
    var color: Color = Theme.ink

    var body: some View {
        let tokens = SwaraParser.parse(cell: text)
        if tokens.isEmpty {
            Color.clear
        } else {
            let scale: CGFloat = switch tokens.count {
            case 1:  1.0
            case 2:  0.78
            case 3:  0.68
            default: 0.56
            }
            HStack(spacing: 1) {
                ForEach(tokens) { tok in
                    SwaraView(token: tok, fontSize: baseSize * scale, color: color)
                }
            }
            .minimumScaleFactor(0.72)
            .lineLimit(1)
        }
    }
}
