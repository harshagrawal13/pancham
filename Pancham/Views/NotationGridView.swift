import SwiftUI

struct NotationGridView: View {
    @Bindable var section: CompositionSection
    let sectionIndex: Int
    let composition: Composition
    let taal: TaalID
    let isRenderMode: Bool
    let isReadOnly: Bool
    let focus: EditorFocus

    private let gutterWidth: CGFloat = 48

    var body: some View {
        let vibhagEnds = taal.vibhagEndIndices
        let markers = taal.markers
        let beatNumbers = taal.beatNumbers
        let matras = taal.matras
        let notationNumbers = Self.computeNotationNumbers(for: section.lines)

        VStack(spacing: 0) {
            // Taal header (markers + beat numbers)
            HStack(spacing: 0) {
                Color.clear.frame(width: gutterWidth)
                VStack(spacing: 0) {
                    // Marker row (X, 2, 0, 3)
                    HStack(spacing: 0) {
                        ForEach(0..<matras, id: \.self) { i in
                            let marker = i < markers.count ? markers[i] : ""
                            Text(marker)
                                .font(Theme.ui(10, weight: marker == "X" ? .semibold : .regular))
                                .foregroundStyle(marker == "X" ? Theme.accent : Theme.muted)
                                .frame(maxWidth: .infinity)
                                .frame(height: 20)
                                .overlay(alignment: .trailing) {
                                    dividerTrailing(i: i, total: matras, vibhagEnds: vibhagEnds)
                                }
                        }
                    }
                    .background(Theme.taalBg)

                    Rectangle().fill(Theme.gridRule).frame(height: 0.5)

                    // Beat number row (e.g. 1...16, or 9...16 1...8 for Teentaal from Khali)
                    HStack(spacing: 0) {
                        ForEach(0..<matras, id: \.self) { i in
                            let beatNum = i < beatNumbers.count ? beatNumbers[i] : (i + 1)
                            Text("\(beatNum)")
                                .font(Theme.ui(9.5, weight: beatNum == 1 ? .semibold : .regular))
                                .foregroundStyle(beatNum == 1 ? Theme.accent : Theme.muted.opacity(0.85))
                                .frame(maxWidth: .infinity)
                                .frame(height: 18)
                                .overlay(alignment: .trailing) {
                                    dividerTrailing(i: i, total: matras, vibhagEnds: vibhagEnds)
                                }
                        }
                    }
                    .background(Theme.taalBg.opacity(0.65))
                }
                .overlay(Rectangle().strokeBorder(Theme.ink, lineWidth: 1))
            }

            // Notation and lyric rows
            ForEach(Array(section.lines.indices), id: \.self) { li in
                let line = section.lines[li]
                LineRowView(
                    line: line,
                    lineIndex: li,
                    sectionIndex: sectionIndex,
                    sectionID: section.id,
                    notationNumber: notationNumbers[li],
                    canDeleteLine: section.lines.count > 1,
                    composition: composition,
                    vibhagEnds: vibhagEnds,
                    isRenderMode: isRenderMode,
                    isReadOnly: isReadOnly,
                    gutterWidth: gutterWidth,
                    focus: focus
                )
            }
        }
    }

    private static func computeNotationNumbers(for lines: [Line]) -> [Int?] {
        var out: [Int?] = []
        out.reserveCapacity(lines.count)
        var counter = 0
        for line in lines {
            if line.type == .notation {
                counter += 1
                out.append(counter)
            } else {
                out.append(nil)
            }
        }
        return out
    }

    @ViewBuilder
    private func dividerTrailing(i: Int, total: Int, vibhagEnds: Set<Int>) -> some View {
        if i < total - 1 {
            let isVibhag = vibhagEnds.contains(i)
            Rectangle()
                .fill(isVibhag ? Theme.ink : Theme.gridRule)
                .frame(width: isVibhag ? 1.25 : 0.5)
        }
    }
}

private struct LineRowView: View {
    @Bindable var line: Line
    let lineIndex: Int
    let sectionIndex: Int
    let sectionID: UUID
    let notationNumber: Int?
    let canDeleteLine: Bool
    let composition: Composition
    let vibhagEnds: Set<Int>
    let isRenderMode: Bool
    let isReadOnly: Bool
    let gutterWidth: CGFloat
    let focus: EditorFocus

    @State private var hoveringGutter = false

    var body: some View {
        let total = line.cells.count
        HStack(spacing: 0) {
            gutter
                .frame(width: gutterWidth)
                .onHover { hoveringGutter = $0 }

            HStack(spacing: 0) {
                ForEach(Array(line.cells.indices), id: \.self) { ci in
                    CellView(
                        cell: line.cells[ci],
                        lineType: line.type,
                        position: EditorFocus.Position(section: sectionIndex, line: lineIndex, cell: ci),
                        composition: composition,
                        isRenderMode: isRenderMode,
                        isReadOnly: isReadOnly,
                        focus: focus
                    )
                    .overlay(alignment: .trailing) {
                        if ci < total - 1 {
                            let isVibhag = vibhagEnds.contains(ci)
                            Rectangle()
                                .fill(isVibhag ? Theme.ink : Theme.gridRule)
                                .frame(width: isVibhag ? 1.25 : 0.5)
                        }
                    }
                }
            }
            .overlay(alignment: .leading) { Rectangle().fill(Theme.ink).frame(width: 1) }
            .overlay(alignment: .trailing) { Rectangle().fill(Theme.ink).frame(width: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.ink).frame(height: 1) }
        }
        .contextMenu {
            if !isRenderMode && !isReadOnly && canDeleteLine {
                Button("Remove row", role: .destructive) {
                    focus.endEditing(composition: composition)
                    composition.removeLine(id: line.id, fromSection: sectionID)
                }
            }
        }
    }

    @ViewBuilder
    private var gutter: some View {
        if line.type == .notation {
            HStack(spacing: 2) {
                if !isRenderMode && !isReadOnly && canDeleteLine && hoveringGutter {
                    Button {
                        focus.endEditing(composition: composition)
                        composition.removeLine(id: line.id, fromSection: sectionID)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Remove row")
                }
                if isRenderMode || isReadOnly {
                    Text(line.label.isEmpty ? (notationNumber.map(String.init) ?? "") : line.label)
                        .font(Theme.ui(10))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    TextField(notationNumber.map(String.init) ?? "", text: $line.label)
                        .textFieldStyle(.plain)
                        .font(Theme.ui(10))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.trailing)
                }
            }
            .padding(.trailing, 8)
        } else {
            HStack {
                if !isRenderMode && !isReadOnly && canDeleteLine && hoveringGutter {
                    Button {
                        focus.endEditing(composition: composition)
                        composition.removeLine(id: line.id, fromSection: sectionID)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Remove lyric row")
                }
                Spacer(minLength: 0)
            }
            .padding(.trailing, 8)
        }
    }
}
