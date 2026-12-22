import SwiftUI

struct NotesView: View {
    @Bindable var composition: Composition
    let isRenderMode: Bool
    let isReadOnly: Bool

    var body: some View {
        let isEmpty = composition.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if (isRenderMode || isReadOnly) && isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Rectangle().fill(Theme.ruleFaint).frame(height: 1)

                Text("NOTES")
                    .font(Theme.ui(9.5, weight: .medium))
                    .tracking(2.2)
                    .foregroundStyle(Theme.muted)

                if isRenderMode || isReadOnly {
                    Text(composition.notes)
                        .font(Theme.display(14))
                        .foregroundStyle(Theme.ink.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextEditor(text: $composition.notes)
                        .font(Theme.display(14))
                        .foregroundStyle(Theme.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 72, maxHeight: 160)
                        .padding(8)
                        .background(Theme.gridBg)
                        .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 1))
                }
            }
        }
    }
}
