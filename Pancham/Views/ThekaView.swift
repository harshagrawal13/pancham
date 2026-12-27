import SwiftUI

/// The bols of a taal, one vibhag to a line, with a disc on the one being played.
struct ThekaView: View {
    let taal: TaalID
    /// Nil while nothing is on.
    let matra: Int?

    var body: some View {
        let theka = taal.theka, markers = taal.markers
        GeometryReader { geo in
            let height = min(geo.size.height / CGFloat(taal.vibhags.count), 124)
            // One column for the tali and khali signs, as wide as half a bol.
            let width = min(geo.size.width / (CGFloat(taal.vibhags.max() ?? 1) + 0.5), 164)
            let size = min(height, width) * 0.35
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(vibhags.enumerated()), id: \.offset) { _, vibhag in
                    let sign = markers[vibhag.lowerBound]
                    HStack(spacing: 0) {
                        Text(sign)
                            .font(Theme.ui(.heading))
                            .foregroundStyle(sign == "X" ? Theme.accent : Theme.soft)
                            .frame(width: width / 2, alignment: .leading)
                        ForEach(vibhag, id: \.self) { index in
                            Text(theka[index].name)
                                .font(Theme.serif(scaled: size))
                                .foregroundStyle(matra == nil || matra == index ? Theme.ink : Theme.soft)
                                .fixedSize()
                                .frame(width: width, height: height)
                                .background {
                                    if matra == index { Circle().fill(Theme.disc).frame(width: size * 2.7, height: size * 2.7) }
                                }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 28)
        .accessibilityElement()
        .accessibilityLabel(theka.map(\.name).joined(separator: " "))
    }

    /// The matras of each vibhag.
    private var vibhags: [Range<Int>] {
        var start = 0
        return taal.vibhags.map { count in
            defer { start += count }
            return start..<(start + count)
        }
    }
}
