import SwiftUI

/// One section as a ruled table that fits a phone: each line of the taal is broken where a vibhag ends, with the words
/// under their swaras in each part.
struct PhoneTable: View {
    let section: CompositionSection
    let index: Int
    let composition: Composition
    let playback: PlaybackEngine
    let writer: Writer
    let onMatra: (Composition.Row, Int) -> Void
    let onLoop: (Composition.Row) -> Void

    /// A line of swaras and the words sung to it. Words may also stand alone.
    private struct Verse: Identifiable {
        var swaras: Int?
        var words: [Int] = []
        var id: Int { swaras ?? words[0] }
    }

    private var verses: [Verse] {
        var verses: [Verse] = []
        for (index, line) in section.lines.enumerated() {
            if line.type == .notation {
                verses.append(Verse(swaras: index))
            } else if verses.isEmpty {
                verses.append(Verse(words: [index]))
            } else {
                verses[verses.count - 1].words.append(index)
            }
        }
        return verses
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(verses.enumerated()), id: \.element.id) { number, verse in
                let row = Composition.Row(section: index, line: verse.id)
                VStack(alignment: .leading, spacing: 0) {
                    LineHead(line: section.lines[verse.id], row: row, number: number + 1, section: section, words: verse.swaras == nil ? [] : verse.words,
                             composition: composition, playback: playback, isWriting: writer.isWriting, onLoop: onLoop)
                    table(verse, row)
                }
                .id(row)
            }
        }
    }

    private func table(_ verse: Verse, _ sungWith: Composition.Row) -> some View {
        let taal = composition.taal
        return VStack(spacing: 0) {
            ForEach(taal.parts, id: \.lowerBound) { part in
                ForEach((verse.swaras.map { [$0] } ?? []) + verse.words, id: \.self) { line in
                    PartRow(line: section.lines[line], row: Composition.Row(section: index, line: line), sungWith: sungWith, part: part,
                            taal: taal, playback: playback, writer: writer, onMatra: onMatra)
                }
                if part.upperBound < taal.matras { Rectangle().fill(Theme.rule).frame(height: 1) }
            }
        }
        .overlay { Rectangle().strokeBorder(Theme.rule, lineWidth: 1) }
    }
}

/// The number or name of a line. Pressing it stays on that line, or while writing opens what can be done to it.
private struct LineHead: View {
    @Bindable var line: Line
    let row: Composition.Row
    let number: Int
    let section: CompositionSection
    let words: [Int]
    let composition: Composition
    let playback: PlaybackEngine
    let isWriting: Bool
    let onLoop: (Composition.Row) -> Void

    @State private var isNaming = false

    var body: some View {
        let text = line.label.isEmpty ? "\(number)" : line.label
        let isLooped = playback.loopedStep.map { composition.row(ofStep: $0) == row } ?? false
        Group {
            if isWriting {
                Menu {
                    Button("Name this line", systemImage: "character.cursor.ibeam") { isNaming = true }
                    ForEach(words, id: \.self) { index in
                        Button("Remove the words", systemImage: "text.badge.minus", role: .destructive) { remove(index) }
                    }
                    if section.lines.count > 1 {
                        Button("Remove this line", systemImage: "trash", role: .destructive) { remove(row.line) }
                    }
                } label: { label(text, "ellipsis", Theme.soft) }
            } else {
                Button { onLoop(row) } label: { label(text, "repeat", isLooped ? Theme.accent : Theme.soft) }
                    .accessibilityLabel("Stay on line \(text)")
                    .accessibilityAddTraits(isLooped ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
        .alert("Name this line", isPresented: $isNaming) {
            TextField("mukhda", text: $line.label)
            Button("Done") {}
        }
    }

    private func remove(_ index: Int) {
        guard section.lines.indices.contains(index) else { return }
        composition.removeLine(id: section.lines[index].id, fromSection: section.id)
    }

    private func label(_ text: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Text(text).font(Theme.ui(.label, weight: .medium))
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.trailing, 24)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

private struct PartRow: View {
    let line: Line
    let row: Composition.Row
    let sungWith: Composition.Row
    let part: Range<Int>
    let taal: TaalID
    let playback: PlaybackEngine
    let writer: Writer
    let onMatra: (Composition.Row, Int) -> Void

    var body: some View {
        let isSwaras = line.type == .notation
        let isCurrent = playback.currentRow == sungWith
        let isFaded = playback.isPlaying && playback.currentRow != nil && !isCurrent
        let now = isCurrent && isSwaras ? playback.current?.cell : nil
        let caret = writer.row == row ? writer.cell : nil

        HStack(spacing: 0) {
            ForEach(part.clamped(to: line.cells.indices), id: \.self) { index in
                Cell(cell: line.cells[index], isSwaras: isSwaras, sign: isSwaras ? taal.markers[index] : "", isNow: now == index,
                     isCaret: caret == index, isWriting: writer.isWriting,
                     color: isFaded ? Theme.faded : isSwaras || (isCurrent && playback.isPlaying) ? Theme.ink : Theme.soft)
                    .overlay(alignment: .trailing) {
                        if index < part.upperBound - 1 {
                            Rectangle().fill(taal.vibhagEndIndices.contains(index) ? Theme.rule : Theme.thin).frame(width: 1)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { onMatra(row, index) }
            }
        }
        .frame(height: isSwaras ? 58 : 32)
        .background(isSwaras ? Theme.swaras : Theme.words)
        .animation(.easeInOut(duration: 0.4), value: isFaded)
    }
}

private struct Cell: View {
    let cell: CellBox
    let isSwaras: Bool
    /// Tali or khali, where a vibhag begins.
    let sign: String
    let isNow: Bool
    let isCaret: Bool
    let isWriting: Bool
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if isCaret {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent, lineWidth: 2).padding(2)
                } else if isNow {
                    Circle().fill(Theme.disc).frame(width: min(44, geo.size.width - 2))
                }
                if isSwaras {
                    if cell.text.isEmpty {
                        if isWriting { Circle().fill(Theme.soft.opacity(0.55)).frame(width: 4, height: 4) }
                    } else {
                        MatraView(text: cell.text, size: min(26, geo.size.width * 0.6), width: geo.size.width - 2, color: isNow ? Theme.ink : color)
                    }
                } else {
                    Text(cell.text)
                        .font(Theme.serif(for: cell.text, .body))
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 2)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .topLeading) {
                Text(sign)
                    .font(Theme.ui(.label, weight: .medium))
                    .foregroundStyle(sign == "X" ? Theme.accent : Theme.soft)
                    .scaleEffect(0.8)
                    .padding(.leading, 3)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(cell.text.isEmpty ? (isSwaras ? "Empty matra" : "No words") : cell.text)
        .accessibilityAddTraits(isCaret ? [.isButton, .isSelected] : .isButton)
    }
}

extension TaalID {
    /// The matras that stand side by side on a phone: whole vibhags, up to eight matras.
    var parts: [Range<Int>] {
        var parts: [Range<Int>] = [], start = 0, end = 0
        for vibhag in vibhags {
            if end > start, end + vibhag - start > 8 {
                parts.append(start..<end)
                start = end
            }
            end += vibhag
        }
        return parts + [start..<end]
    }
}
