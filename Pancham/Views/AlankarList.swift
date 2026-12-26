import SwiftUI

/// The alankars, which follow one another in this order.
struct AlankarList: View {
    let session: RiyazSession

    var body: some View {
        let on = session.page == .alankar && !session.isGrading ? AlankarSession.passes[session.pass].alankar : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Alankars").font(Theme.ui(.label, weight: .medium)).foregroundStyle(Theme.soft).padding(.horizontal, 12).padding(.bottom, 8)
                ForEach(Alankar.all.indices, id: \.self) { index in
                    let isOn = on == index
                    SidebarRow(isSelected: isOn) { session.go(toAlankar: index) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)")
                                .monospacedDigit()
                                .foregroundStyle(isOn ? Theme.accent : Theme.soft)
                                .fixedSize()
                                .frame(width: 20, alignment: .trailing)
                            Text(Alankar.all[index].name).foregroundStyle(isOn ? Theme.ink : Theme.soft).lineLimit(1)
                        }
                        .font(Theme.ui(.body))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
