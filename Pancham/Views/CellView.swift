import SwiftUI

/// Scoped O(1) cell focus coordinator.
/// Only flips `isEditing` on the previously active and newly active `CellBox`, so clicking
/// or Tab-navigating between cells invalidates 2 cells instead of the entire notation grid.
@MainActor
final class EditorFocus {
    struct Position: Equatable {
        let section: Int
        let line: Int
        let cell: Int
    }

    private weak var activeCell: CellBox?
    private(set) var activePosition: Position?
    private var snapshotBeforeEdit: String?

    func beginEditing(cell: CellBox, at pos: Position, composition: Composition) {
        if activeCell === cell { return }
        commitCurrent(composition: composition)
        activeCell = cell
        activePosition = pos
        snapshotBeforeEdit = cell.text
        cell.isEditing = true
    }

    func endEditing(composition: Composition? = nil) {
        if let comp = composition {
            commitCurrent(composition: comp)
        } else {
            activeCell?.isEditing = false
            activeCell = nil
            activePosition = nil
            snapshotBeforeEdit = nil
        }
    }

    private func commitCurrent(composition: Composition) {
        guard let cell = activeCell else { return }
        let before = snapshotBeforeEdit
        let after = cell.text
        cell.isEditing = false
        activeCell = nil
        activePosition = nil
        snapshotBeforeEdit = nil

        if let before, before != after, let um = composition.undoManager {
            um.registerUndo(withTarget: cell) { target in
                let redoVal = target.text
                target.text = before
                um.registerUndo(withTarget: target) { redoTarget in
                    redoTarget.text = redoVal
                }
            }
            um.setActionName("Edit Cell")
        }
    }

    func move(by delta: Int, in composition: Composition) {
        guard let pos = activePosition else { return }
        var s = pos.section
        var l = pos.line
        var c = pos.cell + delta

        while composition.sections.indices.contains(s) {
            let lines = composition.sections[s].lines
            while lines.indices.contains(l) {
                let cells = lines[l].cells
                if cells.indices.contains(c) {
                    beginEditing(cell: cells[c], at: Position(section: s, line: l, cell: c), composition: composition)
                    return
                }
                if delta > 0 {
                    l += 1
                    c = 0
                } else {
                    l -= 1
                    if lines.indices.contains(l) {
                        c = lines[l].cells.count - 1
                    }
                }
            }
            if delta > 0 {
                s += 1
                l = 0
                c = 0
            } else {
                s -= 1
                if composition.sections.indices.contains(s) {
                    l = composition.sections[s].lines.count - 1
                    c = composition.sections[s].lines[l].cells.count - 1
                }
            }
        }
        endEditing(composition: composition)
    }
}

struct CellView: View {
    @Bindable var cell: CellBox
    let lineType: LineType
    let position: EditorFocus.Position
    let composition: Composition
    let isRenderMode: Bool
    let isReadOnly: Bool
    let focus: EditorFocus

    @FocusState private var fieldFocused: Bool

    var body: some View {
        let editing = cell.isEditing && !isRenderMode && !isReadOnly
        Group {
            if editing {
                TextField("", text: $cell.text)
                    .textFieldStyle(.plain)
                    .font(lineType == .notation ? Theme.mono(13) : Theme.devanagari(13))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .focused($fieldFocused)
                    .onSubmit {
                        focus.move(by: 1, in: composition)
                    }
                    .onKeyPress(.tab, phases: .down) { press in
                        let delta = press.modifiers.contains(.shift) ? -1 : 1
                        focus.move(by: delta, in: composition)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        focus.endEditing(composition: composition)
                        return .handled
                    }
                    .onAppear {
                        DispatchQueue.main.async {
                            fieldFocused = true
                        }
                    }
                    .onChange(of: fieldFocused) { _, focused in
                        if !focused && cell.isEditing {
                            focus.endEditing(composition: composition)
                        }
                    }
            } else {
                displayContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !isRenderMode && !isReadOnly else { return }
                        focus.beginEditing(cell: cell, at: position, composition: composition)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: lineType == .notation ? 42 : 30)
        .background(editing ? Theme.paper : (lineType == .notation ? Theme.gridBg : Theme.lyricBg))
        .overlay {
            if editing {
                Rectangle().strokeBorder(Theme.accent, lineWidth: 1.5)
            }
        }
    }

    @ViewBuilder
    private var displayContent: some View {
        if lineType == .notation {
            RenderedCell(text: cell.text)
                .padding(.horizontal, 2)
        } else {
            Text(cell.text)
                .font(Self.isDevanagari(cell.text) ? Theme.devanagari(12.5) : Theme.display(13, italic: true))
                .foregroundStyle(Theme.ink.opacity(0.88))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 2)
        }
    }

    private static func isDevanagari(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
    }
}
