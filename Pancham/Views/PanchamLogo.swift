import SwiftUI

/// The प with its dot, drawn so that it follows the ink by day and by night.
struct PanchamLogo: View {
    var height: CGFloat = 40

    var body: some View {
        ZStack {
            Letter().fill(Theme.ink, style: FillStyle(eoFill: true))
            Dot().fill(Theme.accent)
        }
        .frame(width: height * Self.box.width / Self.box.height, height: height)
        .accessibilityHidden(true)
    }

    /// The part of the 512 pt logo that holds the drawing.
    fileprivate static let box = CGRect(x: 146, y: 96, width: 215, height: 320)

    private struct Letter: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.addLines([(152, 200), (341, 200), (355, 217), (355, 220.5), (311, 220.5), (311, 410), (307, 410),
                        (289, 397.5), (290.5, 324)].map { CGPoint(x: $0.0, y: $0.1) })
            p.addCurve(to: CGPoint(x: 248, y: 345), control1: CGPoint(x: 272, y: 340), control2: CGPoint(x: 260, y: 345))
            p.addCurve(to: CGPoint(x: 205, y: 325), control1: CGPoint(x: 233, y: 345), control2: CGPoint(x: 218, y: 335))
            p.addCurve(to: CGPoint(x: 192, y: 295), control1: CGPoint(x: 196, y: 317), control2: CGPoint(x: 192, y: 307))
            for (x, y) in [(192.0, 220.5), (166.0, 220.5), (152.0, 203.0)] { p.addLine(to: CGPoint(x: x, y: y)) }
            p.closeSubpath()
            // The space inside the letter
            p.move(to: CGPoint(x: 214, y: 220.5))
            p.addLine(to: CGPoint(x: 214, y: 303))
            p.addCurve(to: CGPoint(x: 238, y: 327.5), control1: CGPoint(x: 214, y: 318), control2: CGPoint(x: 223, y: 327.5))
            p.addCurve(to: CGPoint(x: 290, y: 295), control1: CGPoint(x: 256, y: 327.5), control2: CGPoint(x: 276, y: 314))
            p.addLine(to: CGPoint(x: 290, y: 220.5))
            p.closeSubpath()
            return p.fitted(to: rect)
        }
    }

    private struct Dot: Shape {
        func path(in rect: CGRect) -> Path {
            Path(ellipseIn: CGRect(x: 227, y: 101, width: 58, height: 58)).fitted(to: rect)
        }
    }
}

private extension Path {
    func fitted(to rect: CGRect) -> Path {
        let box = PanchamLogo.box, scale = rect.height / box.height
        return applying(CGAffineTransform(translationX: -box.minX, y: -box.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)))
    }
}
