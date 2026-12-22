import SwiftUI

struct PanchamLogo: View {
    var size: CGFloat = 64

    var body: some View {
        Image("PanchamLogo")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
    }
}

struct PanchamStackedLockup: View {
    var markSize: CGFloat = 72

    var body: some View {
        VStack(spacing: 10) {
            PanchamLogo(size: markSize)
            VStack(spacing: 2) {
                Text("Pancham")
                    .font(Theme.display(26, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text("पंचम")
                    .font(Theme.devanagari(15))
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}

struct PanchamHorizontalLockup: View {
    var markSize: CGFloat = 26

    var body: some View {
        HStack(spacing: 8) {
            PanchamLogo(size: markSize)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Pancham")
                    .font(Theme.display(17, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text("पंचम")
                    .font(Theme.devanagari(12))
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}
