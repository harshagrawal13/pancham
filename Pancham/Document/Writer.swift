import Foundation
import Observation

/// The caret on the page. Swaras are typed straight onto the notation: letters add to a matra, Space moves on, Tab
/// goes to the words under it and Return to the next line. Words are typed in a text field at the same place.
@MainActor @Observable
final class Writer {
    enum Key: Equatable {
        case letter(Character)
        /// A whole swara at once, as the phone's keys give it, such as `.M'`.
        case swara(String)
        case space, delete, tab, enter, left, right, up, down
    }

    private(set) var isWriting = false
    /// The line being written. Rows watch this, so that moving within a line redraws only that line.
    private(set) var row: Composition.Row?
    private(set) var cell = 0

    /// Called with each swara as it is written, to be heard.
    @ObservationIgnored var onSwara: ((String) -> Void)?
    @ObservationIgnored private var composition: Composition?
    /// Whether the next letter starts the matra over.
    @ObservationIgnored private var isFresh = true
    /// A "." or "^" typed ahead of its swara.
    @ObservationIgnored private var octave = ""

    /// No more than fit in one matra.
    private static let mostSwaras = 4

    func begin(_ composition: Composition, at row: Composition.Row? = nil, cell: Int = 0) {
        self.composition = composition
        isWriting = true
        if let row = row ?? composition.rows(of: .notation).first { move(to: row, cell) }
    }

    func end() {
        isWriting = false
        composition = nil
        row = nil
        cell = 0
        octave = ""
    }

    func move(to row: Composition.Row, _ cell: Int) {
        if self.row != row { self.row = row }
        if self.cell != cell { self.cell = cell }
        isFresh = true
        octave = ""
    }

    /// The matra the caret is on.
    var box: CellBox? {
        guard let line, line.cells.indices.contains(cell) else { return nil }
        return line.cells[cell]
    }

    /// Whether the caret is in the words, where a text field takes the typing.
    var isInWords: Bool { line?.type == .lyric }

    func press(_ key: Key) {
        guard let composition else { return }
        guard let row, let line, line.cells.indices.contains(cell) else {
            begin(composition)          // the line it was on is gone
            return
        }
        switch key {
        case .space, .right:
            if !step(by: 1), key == .space, line.type == .notation { newLine() }
        case .left:
            step(by: -1)
        case .down:
            climb(by: 1)
        case .up:
            climb(by: -1)
        case .tab:
            if line.type == .lyric {
                move(to: Composition.Row(section: row.section, line: swarasAbove(row)), cell)
            } else {
                let lines = composition.sections[row.section].lines, below = row.line + 1
                if !lines.indices.contains(below) || lines[below].type != .lyric {
                    composition.addWords(under: row.line, inSection: row.section)
                }
                move(to: Composition.Row(section: row.section, line: below), cell)
            }
        case .enter:
            if line.type == .lyric { step(by: 1) } else { newLine() }
        case .delete:
            let swaras = line.cells[cell].text.split(separator: " ")
            if swaras.isEmpty { step(by: -1) } else { write(isFresh ? "" : swaras.dropLast().joined(separator: " ")) }
        case .letter(let letter):
            type(letter)
        case .swara(let swara):
            add(swara)
        }
    }

    // MARK: - Typing

    private func type(_ letter: Character) {
        guard let line, line.type == .notation else { return }
        let text = line.cells[cell].text
        switch letter {
        case ".", "^":
            octave = String(letter)
        case "'":
            guard text.hasSuffix("M") else { return }
            write(text + "'")
            hear()
        case "S", "R", "G", "M", "P", "D", "N", "r", "g", "d", "n", "s", "m", "p", "-":
            // Sa, Ma and Pa have no komal form, so their small letters mean the same as the large ones.
            let swara = letter == "-" ? "-" : octave + ("smp".contains(letter) ? letter.uppercased() : String(letter))
            add(swara)
        default:
            break
        }
    }

    private func add(_ swara: String) {
        guard let line, line.type == .notation else { return }
        octave = ""
        let text = line.cells[cell].text
        if isFresh || text.isEmpty {
            write(swara)
        } else if text.split(separator: " ").count < Self.mostSwaras {
            write(text + " " + swara)
        } else {
            return
        }
        hear()
    }

    private func write(_ text: String) {
        guard let composition, let row, let box else { return }
        isFresh = false
        guard box.text != text else { return }
        composition.registerCellUndo(section: row.section, line: row.line, cell: cell, restoring: box.text)
        box.text = text
    }

    private func hear() {
        if let swara = line?.cells[cell].text.split(separator: " ").last, swara != "-" { onSwara?(String(swara)) }
    }

    // MARK: - Moving

    /// Looked up each time: undoing a larger edit replaces the lines and cells of the notation.
    private var line: Line? {
        guard let composition, let row, composition.sections.indices.contains(row.section),
              composition.sections[row.section].lines.indices.contains(row.line) else { return nil }
        return composition.sections[row.section].lines[row.line]
    }

    /// To the matra before or after, on another line of the same kind if need be.
    @discardableResult
    private func step(by delta: Int) -> Bool {
        guard let composition, let row, let line else { return false }
        let rows = composition.rows(of: line.type), matras = composition.taal.matras
        guard let here = rows.firstIndex(of: row) else { return false }
        let target = here * matras + cell + delta
        guard target >= 0, target < rows.count * matras else { return false }
        move(to: rows[target / matras], target % matras)
        return true
    }

    private func climb(by delta: Int) {
        guard let composition, let row, let line else { return }
        let rows = composition.rows(of: line.type)
        guard let here = rows.firstIndex(of: row), rows.indices.contains(here + delta) else { return }
        move(to: rows[here + delta], cell)
    }

    /// The next line of swaras in the section, made if there is none.
    private func newLine() {
        guard let composition, let row else { return }
        let section = composition.sections[row.section]
        let next = section.lines.indices.first { $0 > row.line && section.lines[$0].type == .notation }
        if next == nil { composition.addLine(type: .notation, toSection: section.id) }
        move(to: Composition.Row(section: row.section, line: next ?? section.lines.count - 1), 0)
    }

    private func swarasAbove(_ row: Composition.Row) -> Int {
        let lines = composition?.sections[row.section].lines ?? []
        return lines.indices.last { $0 < row.line && lines[$0].type == .notation } ?? row.line
    }
}
