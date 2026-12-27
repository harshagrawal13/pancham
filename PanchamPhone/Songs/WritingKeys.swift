import SwiftUI

/// What to write with: keys for the swaras, or the phone's own keyboard for the words.
struct WritingKeys: View {
    let writer: Writer
    let composition: Composition

    var body: some View {
        Group {
            if writer.isInWords {
                WordsField(writer: writer, composition: composition)
            } else {
                SwaraKeys(writer: writer)
            }
        }
        .background(Theme.well)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

/// The saptak as a harmonium has it: shudh swaras below, komal and tivra over the ones they belong to.
private struct SwaraKeys: View {
    let writer: Writer

    /// Stays on until it is turned off, for a passage in the mandra or taar saptak.
    @State private var octave = ""

    private static let upper: [String?] = [nil, "r", "g", "M'", nil, "d", "n"]
    private static let lower = ["S", "R", "G", "M", "P", "D", "N"]

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                ForEach(Self.upper.indices, id: \.self) { index in
                    if let swara = Self.upper[index] { key(swara) } else { Color.clear.frame(height: 46) }
                }
            }
            GridRow {
                ForEach(Self.lower, id: \.self) { key($0) }
            }
            GridRow {
                octaveKey(".", "Mandra")
                octaveKey("^", "Taar")
                Key(label: "Hold") { writer.press(.swara("-")) } content: { swara("-") }
                tool("delete.left", "Delete", .delete)
                tool("textformat", "Words", .tab)
                tool("return", "New line", .enter)
                tool("arrow.right", "Next matra", .space, isMain: true)
            }
        }
        .padding(8)
    }

    private func key(_ name: String) -> some View {
        Key(label: octave + name) { writer.press(.swara(octave + name)) } content: { swara(octave + name) }
    }

    private func octaveKey(_ mark: String, _ label: String) -> some View {
        let isOn = octave == mark
        return Key(label: label, isOn: isOn) { octave = isOn ? "" : mark } content: { swara(mark + "S", isOn ? Theme.accent : Theme.soft) }
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func tool(_ symbol: String, _ label: String, _ press: Writer.Key, isMain: Bool = false) -> some View {
        Key(label: label, isMain: isMain) { writer.press(press) } content: {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(isMain ? Theme.bg : Theme.ink)
        }
    }

    @ViewBuilder
    private func swara(_ text: String, _ color: Color = Theme.ink) -> some View {
        if let token = SwaraParser.parseToken(Substring(text)) { SwaraView(token: token, fontSize: 21, color: color) }
    }
}

private struct Key<Content: View>: View {
    let label: String
    var isOn = false
    var isMain = false
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(isMain ? Theme.accent : isOn ? Theme.disc : Theme.raised, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// One field for all the words, so that the keyboard stays up from matra to matra. Space goes to the next one.
private struct WordsField: View {
    let writer: Writer
    let composition: Composition

    @State private var edit = WordsEdit()

    var body: some View {
        HStack(spacing: 8) {
            step("chevron.left", "Matra before", .left)
            WordsInput(text: writer.box?.text ?? "", onText: write) { press(.enter) }
                .frame(height: Theme.touch)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 9))
            step("chevron.right", "Next matra", .right)
            Button("Swaras") { press(.tab) }
                .font(Theme.ui(.body, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(height: Theme.touch)
                .padding(.horizontal, 6)
        }
        .padding(8)
        .onAppear { edit.follow(writer, in: composition) }
        .onChange(of: WordsEdit.Place(writer)) { edit.follow(writer, in: composition) }
        .onDisappear { edit.follow(writer, in: composition) }
    }

    private func press(_ key: Writer.Key) {
        writer.press(key)
        edit.follow(writer, in: composition)
    }

    /// Puts what was typed on the page, a word to each matra, and returns what the field should show now.
    private func write(_ typed: String) -> String {
        let words = typed.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace)
        for (index, word) in words.enumerated() {
            if index > 0 {
                let place = WordsEdit.Place(writer)
                press(.space)
                if WordsEdit.Place(writer) == place { break }           // the last matra of the song
                // Only arriving at a matra leaves its words alone.
                if word.isEmpty { continue }
            }
            if let box = writer.box, box.text != word { box.text = String(word) }
        }
        return writer.box?.text ?? ""
    }

    private func step(_ symbol: String, _ label: String, _ key: Writer.Key) -> some View {
        Button { press(key) } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 40, height: Theme.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Makes everything typed at one matra a single step to undo.
@MainActor
private final class WordsEdit {
    struct Place: Equatable {
        let row: Composition.Row?
        let cell: Int

        @MainActor init(_ writer: Writer) {
            row = writer.row
            cell = writer.cell
        }
    }

    private var place: Place?
    private var before = ""

    /// Called wherever the caret may have moved. The matra it left can be undone from here on.
    func follow(_ writer: Writer, in composition: Composition) {
        let now = Place(writer)
        guard now != place else { return }
        keepUndo(in: composition)
        place = now
        before = writer.isInWords ? writer.box?.text ?? "" : ""
    }

    private func keepUndo(in composition: Composition) {
        guard let place, let row = place.row, composition.sections.indices.contains(row.section),
              composition.sections[row.section].lines.indices.contains(row.line) else { return }
        let line = composition.sections[row.section].lines[row.line]
        guard line.type == .lyric, line.cells.indices.contains(place.cell), line.cells[place.cell].text != before else { return }
        composition.registerCellUndo(section: row.section, line: row.line, cell: place.cell, restoring: before)
    }
}

/// UIKit's own field, because SwiftUI's hears of a new text too late: at a space, the letters typed before it caught up
/// would land in the wrong matra.
private struct WordsInput: UIViewRepresentable {
    let text: String
    let onText: (String) -> String
    let onReturn: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = Field()
        field.placeholder = "Words for this matra"
        field.font = .systemFont(ofSize: Theme.TextSize.body.rawValue)
        field.textColor = UIColor(Theme.ink)
        field.tintColor = UIColor(Theme.accent)
        field.textAlignment = .center
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.returnKeyType = .next
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: WordsInput

        init(_ parent: WordsInput) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            let shown = parent.onText(field.text ?? "")
            if field.text != shown { field.text = shown }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onReturn()
            return false
        }
    }

    /// Brings the keyboard up as soon as it is on screen.
    private final class Field: UITextField {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { becomeFirstResponder() }
        }
    }
}
