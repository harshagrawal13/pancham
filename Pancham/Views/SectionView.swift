import SwiftUI

struct SectionView: View {
    @Bindable var section: CompositionSection
    let sectionIndex: Int
    let composition: Composition
    let canRemove: Bool
    let isRenderMode: Bool
    let isReadOnly: Bool
    let focus: EditorFocus
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Section header
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Color.clear.frame(width: 48, height: 1)

                if isRenderMode || isReadOnly {
                    if !section.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(section.name)
                            .font(Theme.devanagari(18, weight: .medium))
                            .foregroundStyle(Theme.ink)
                    }
                } else {
                    TextField("स्थायी", text: $section.name)
                        .textFieldStyle(.plain)
                        .font(Theme.devanagari(18, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: 260)
                }

                Rectangle()
                    .fill(Theme.ruleFaint)
                    .frame(height: 1)

                if canRemove && !isRenderMode && !isReadOnly {
                    Button("Remove", action: onRemove)
                        .buttonStyle(.plain)
                        .font(Theme.ui(10.5))
                        .foregroundStyle(Theme.danger.opacity(0.85))
                }
            }

            // Notation grid
            NotationGridView(
                section: section,
                sectionIndex: sectionIndex,
                composition: composition,
                taal: composition.taal,
                isRenderMode: isRenderMode,
                isReadOnly: isReadOnly,
                focus: focus
            )

            // Add row buttons (edit mode only)
            if !isRenderMode && !isReadOnly {
                HStack(spacing: 10) {
                    Spacer().frame(width: 48)
                    DashedButton("+ Notation row") {
                        focus.endEditing(composition: composition)
                        composition.addLine(type: .notation, toSection: section.id)
                    }
                    DashedButton("+ Lyric row") {
                        focus.endEditing(composition: composition)
                        composition.addLine(type: .lyric, toSection: section.id)
                    }
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
    }

}

/// The "+ …" buttons that add rows and sections to the page.
struct DashedButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.ui(11))
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Theme.ruleFaint, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                )
        }
        .buttonStyle(.plain)
    }
}
