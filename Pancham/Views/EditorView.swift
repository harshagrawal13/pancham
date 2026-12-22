import SwiftUI

struct EditorView: View {
    @Bindable var composition: Composition
    let isRenderMode: Bool
    let isReadOnly: Bool

    @State private var focus = EditorFocus()
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ZStack {
            // Archival paper sheet with sibling shadow layer (avoids re-rasterizing text shadow)
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.paper)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                .shadow(color: .black.opacity(0.11), radius: 24, y: 8)

            VStack(alignment: .leading, spacing: 28) {
                MetaHeaderView(
                    composition: composition,
                    isRenderMode: isRenderMode,
                    isReadOnly: isReadOnly
                )

                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(Array(composition.sections.indices), id: \.self) { si in
                        let section = composition.sections[si]
                        SectionView(
                            section: section,
                            sectionIndex: si,
                            composition: composition,
                            canRemove: composition.sections.count > 1,
                            isRenderMode: isRenderMode,
                            isReadOnly: isReadOnly,
                            focus: focus,
                            onRemove: {
                                focus.endEditing(composition: composition)
                                composition.removeSection(id: section.id)
                            }
                        )
                    }
                }

                if !isRenderMode && !isReadOnly {
                    DashedButton("+ Section") {
                        focus.endEditing(composition: composition)
                        composition.addSection()
                    }
                    .padding(.leading, 58)
                }

                NotesView(
                    composition: composition,
                    isRenderMode: isRenderMode,
                    isReadOnly: isReadOnly
                )

                if !isRenderMode && !isReadOnly {
                    LegendView()
                }
            }
            .padding(.horizontal, 64)
            .padding(.vertical, 52)
        }
        .overlay(alignment: .top) {
            PaperTopRule().frame(height: 3)
        }
        .frame(maxWidth: 860)
        .onAppear {
            composition.undoManager = undoManager
        }
        .onChange(of: undoManager) { _, um in
            composition.undoManager = um
        }
        .onChange(of: isRenderMode) { _, render in
            if render {
                focus.endEditing(composition: composition)
            }
        }
        .onChange(of: isReadOnly) { _, ro in
            if ro {
                focus.endEditing(composition: composition)
            }
        }
        .onDisappear {
            focus.endEditing(composition: composition)
        }
    }
}
