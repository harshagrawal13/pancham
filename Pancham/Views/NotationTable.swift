import SwiftUI

/// What a page of notation needs to know about, and tell, the rest of the window.
struct PageActions {
    /// A matra was clicked: to write there, or to play from there.
    let onMatra: (Composition.Row, Int) -> Void
    let onLoop: (Composition.Row) -> Void
    let onDone: () -> Void
}

/// One section as a ruled table: the taal along the top, then each line of swaras over its words.
struct NotationTable: View {
    let section: CompositionSection
    let index: Int
    let composition: Composition
    let playback: PlaybackEngine
    let writer: Writer
    let actions: PageActions

    static let gutter: CGFloat = 52
    @State private var width: CGFloat = 0

    var body: some View {
        let taal = composition.taal
        let cellWidth = max(1, (width - Self.gutter) / CGFloat(taal.matras))

        VStack(spacing: 0) {
            header(taal)
            ForEach(Array(section.lines.enumerated()), id: \.element.id) { li, line in
                TableRow(
                    line: line,
                    row: Composition.Row(section: index, line: li),
                    sungWith: Composition.Row(section: index, line: swaras(over: li)),
                    number: section.lines[...li].filter { $0.type == .notation }.count,
                    hasWordsBelow: li + 1 < section.lines.count && section.lines[li + 1].type == .lyric,
                    composition: composition,
                    playback: playback,
                    writer: writer,
                    cellWidth: cellWidth,
                    actions: actions,
                    onRemove: section.lines.count > 1 ? { composition.removeLine(id: line.id, fromSection: section.id) } : nil
                )
                .id(Composition.Row(section: index, line: li))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// The line of swaras that a row of words belongs to, or the line itself.
    private func swaras(over line: Int) -> Int {
        section.lines[...line].lastIndex { $0.type == .notation } ?? line
    }

    private func header(_ taal: TaalID) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<taal.matras, id: \.self) { i in
                let isSam = taal.markers[i] == "X"
                VStack(spacing: 0) {
                    Text(taal.markers[i]).frame(height: 22)
                    Text("\(taal.beatNumbers[i])").monospacedDigit().frame(height: 22)
                }
                .font(Theme.ui(.label, weight: isSam ? .medium : .regular))
                .foregroundStyle(isSam ? Theme.accent : Theme.soft)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .overlay(alignment: .trailing) { MatraRule(after: i, taal: taal) }
            }
        }
        .background(Theme.words)
        .overlay { Rectangle().strokeBorder(Theme.rule, lineWidth: 1) }
        .padding(.leading, Self.gutter)
        .accessibilityHidden(true)
    }
}

/// The line between one matra and the next: dark where a vibhag ends.
private struct MatraRule: View {
    let after: Int
    let taal: TaalID

    var body: some View {
        if after < taal.matras - 1 {
            Rectangle()
                .fill(taal.vibhagEndIndices.contains(after) ? Theme.rule : Theme.thin)
                .frame(width: 1)
        }
    }
}

private struct TableRow: View {
    @Bindable var line: Line
    let row: Composition.Row
    let sungWith: Composition.Row
    let number: Int
    let hasWordsBelow: Bool
    let composition: Composition
    let playback: PlaybackEngine
    let writer: Writer
    let cellWidth: CGFloat
    let actions: PageActions
    /// Nil for the only line of a section.
    let onRemove: (() -> Void)?

    @State private var overGutter = false

    var body: some View {
        let isSwaras = line.type == .notation
        let isCurrent = playback.currentRow == sungWith
        let isFaded = playback.isPlaying && playback.currentRow != nil && !isCurrent
        let now = isCurrent && isSwaras ? playback.current?.cell : nil
        let caret = writer.row == row ? writer.cell : nil

        HStack(spacing: 0) {
            gutter(isSwaras: isSwaras)
                .frame(width: NotationTable.gutter - 16, height: isSwaras ? 56 : 34)
                .padding(.trailing, 16)
                .contentShape(Rectangle())
                .onHover { overGutter = $0 }

            HStack(spacing: 0) {
                ForEach(line.cells.indices, id: \.self) { ci in
                    Group {
                        if isSwaras {
                            SwaraCell(cell: line.cells[ci], width: cellWidth, isNow: now == ci, isCaret: caret == ci,
                                      isWriting: writer.isWriting, color: isFaded ? Theme.faded : Theme.ink)
                        } else {
                            WordCell(cell: line.cells[ci], row: row, index: ci, isCaret: caret == ci, composition: composition,
                                     writer: writer, color: isFaded ? Theme.faded : isCurrent && playback.isPlaying ? Theme.ink : Theme.soft,
                                     onDone: actions.onDone)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { MatraRule(after: ci, taal: composition.taal) }
                    .contentShape(Rectangle())
                    .onTapGesture { actions.onMatra(playback.isPlaying ? sungWith : row, ci) }
                }
            }
            .frame(height: isSwaras ? 56 : 34)
            .background(isSwaras ? Theme.swaras : Theme.words)
            .overlay(alignment: .bottom) { Rectangle().fill(hasWordsBelow ? Theme.thin : Theme.rule).frame(height: 1) }
            .overlay(alignment: .leading) { Rectangle().fill(Theme.rule).frame(width: 1) }
            .overlay(alignment: .trailing) { Rectangle().fill(Theme.rule).frame(width: 1) }
        }
        .animation(.easeInOut(duration: 0.4), value: isFaded)
        .contextMenu {
            if writer.isWriting, let onRemove {
                Button(isSwaras ? "Remove this line" : "Remove these words", role: .destructive, action: onRemove)
            }
        }
    }

    @ViewBuilder
    private func gutter(isSwaras: Bool) -> some View {
        if writer.isWriting {
            HStack(spacing: 4) {
                if overGutter, let onRemove {
                    Button(action: onRemove) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.soft)
                    }
                    .buttonStyle(.plain)
                    .help(isSwaras ? "Remove this line" : "Remove these words")
                }
                if isSwaras {
                    TextField("\(number)", text: $line.label)
                        .textFieldStyle(.plain)
                        .font(Theme.ui(.body))
                        .foregroundStyle(Theme.soft)
                        .multilineTextAlignment(.trailing)
                        .help("A name for this line, such as mukhda")
                } else {
                    Spacer(minLength: 0)
                }
            }
        } else if isSwaras {
            LineNumber(text: line.label.isEmpty ? "\(number)" : line.label,
                       isLooped: playback.loopedStep.map { composition.row(ofStep: $0) == row } ?? false,
                       isHovered: overGutter) { actions.onLoop(row) }
        } else {
            Color.clear         // keeps the words in line with the swaras above them
        }
    }
}

/// The number of a line. Clicking it stays on that line.
private struct LineNumber: View {
    let text: String
    let isLooped: Bool
    let isHovered: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLooped || isHovered { Image(systemName: "repeat").font(.system(size: 10, weight: .medium)) }
                Text(text).font(Theme.ui(.body, weight: isLooped ? .medium : .regular)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isLooped ? Theme.accent : isHovered ? Theme.ink : Theme.soft)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isLooped ? "Play on past this line" : "Stay on this line")
        .accessibilityLabel("Stay on line \(text)")
        .accessibilityAddTraits(isLooped ? .isSelected : [])
    }
}

private struct SwaraCell: View {
    let cell: CellBox
    let width: CGFloat
    let isNow: Bool
    let isCaret: Bool
    let isWriting: Bool
    let color: Color

    @State private var hovering = false

    var body: some View {
        let disc = min(46, width - 4)
        ZStack {
            if isCaret {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent, lineWidth: 1.5).padding(3)
            } else if isNow || hovering {
                Circle().fill(isNow ? Theme.disc : Theme.line.opacity(0.6)).frame(width: disc, height: disc)
            }
            if cell.text.isEmpty {
                if isWriting { Circle().fill(Theme.soft.opacity(0.55)).frame(width: 4, height: 4) }
            } else {
                MatraView(text: cell.text, size: min(28, max(15, width * 0.6)), width: width, color: isNow ? Theme.ink : color)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel(cell.text.isEmpty ? "Empty matra" : cell.text)
        .accessibilityAddTraits(.isButton)
    }
}

private struct WordCell: View {
    @Bindable var cell: CellBox
    let row: Composition.Row
    let index: Int
    let isCaret: Bool
    let composition: Composition
    let writer: Writer
    let color: Color
    let onDone: () -> Void

    var body: some View {
        if isCaret {
            WordField(cell: cell, row: row, index: index, composition: composition, writer: writer, onDone: onDone)
        } else {
            Text(cell.text)
                .font(Theme.serif(for: cell.text, .body))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The words under one matra, being typed. Space and Return go to the next matra, Tab back up to the swaras.
private struct WordField: View {
    @Bindable var cell: CellBox
    let row: Composition.Row
    let index: Int
    let composition: Composition
    let writer: Writer
    let onDone: () -> Void

    @FocusState private var isFocused: Bool
    @State private var before = ""

    var body: some View {
        TextField("", text: $cell.text)
            .textFieldStyle(.plain)
            .font(Theme.serif(for: cell.text, .body))
            .foregroundStyle(Theme.ink)
            .multilineTextAlignment(.center)
            .focused($isFocused)
            .onSubmit { writer.press(.enter) }
            .onKeyPress(.space) { writer.press(.space); return .handled }
            .onKeyPress(.tab) { writer.press(.tab); return .handled }
            .onKeyPress(.upArrow) { writer.press(.up); return .handled }
            .onKeyPress(.downArrow) { writer.press(.down); return .handled }
            .onKeyPress(.escape) { onDone(); return .handled }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 1.5) }
            .onAppear {
                before = cell.text
                DispatchQueue.main.async { isFocused = true }
            }
            .onDisappear {
                if cell.text != before {
                    composition.registerCellUndo(section: row.section, line: row.line, cell: index, restoring: before)
                }
            }
    }
}
