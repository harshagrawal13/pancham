import Foundation
import Observation

enum LineType: String, Codable, Sendable {
    case notation
    case lyric
}

/// One step in a composition's performance order.
struct PerformanceStep: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID = UUID()
    var section: Int
    var line: Int
    var repeats: Int = 1

    init(id: UUID = UUID(), section: Int, line: Int, repeats: Int = 1) {
        self.id = id
        self.section = section
        self.line = line
        self.repeats = max(1, repeats)
    }

    enum CodingKeys: String, CodingKey {
        case id, section, line, repeats
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.section = try c.decode(Int.self, forKey: .section)
        self.line = try c.decode(Int.self, forKey: .line)
        self.repeats = max(1, try c.decodeIfPresent(Int.self, forKey: .repeats) ?? 1)
    }
}

/// Musical form — determines whether playback & Now Playing follow structured repeats
/// (with returning mukhda) or play lines linearly.
enum CompositionForm: String, CaseIterable, Codable, Identifiable, Sendable {
    case sargamGeet
    case chotaKhayal
    case bandish
    case bollywoodSong

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sargamGeet:    return "Sargam Geet"
        case .chotaKhayal:   return "Chota Khayal"
        case .bandish:       return "Bandish"
        case .bollywoodSong: return "Bollywood Song"
        }
    }

    var isStructured: Bool {
        switch self {
        case .sargamGeet, .chotaKhayal: return true
        case .bandish, .bollywoodSong:  return false
        }
    }
}

/// Observable box for a single cell so typing invalidates ONLY this cell.
@Observable
final class CellBox: Identifiable {
    let id = UUID()

    var text: String {
        didSet {
            if text != oldValue {
                onChange?()
            }
        }
    }

    @ObservationIgnored var onChange: (() -> Void)?

    init(_ text: String = "", onChange: (() -> Void)? = nil) {
        self.text = text
        self.onChange = onChange
    }
}

@Observable
final class Line: Identifiable, Codable {
    let id = UUID()

    var type: LineType {
        didSet { if type != oldValue { onChange?() } }
    }

    var cells: [CellBox] {
        didSet {
            // Cells added when a taal grows must report edits too, or typing in them is never saved.
            for cell in cells where cell.onChange == nil { cell.onChange = onChange }
            onChange?()
        }
    }

    /// Optional performer-facing label (e.g. "mukhda", "taan 1"). Empty uses the auto number.
    var label: String {
        didSet { if label != oldValue { onChange?() } }
    }

    @ObservationIgnored var onChange: (() -> Void)? {
        didSet {
            for cell in cells {
                cell.onChange = onChange
            }
        }
    }

    init(type: LineType = .notation, cells: [String] = [], label: String = "", onChange: (() -> Void)? = nil) {
        self.type = type
        self.label = label
        self.onChange = onChange
        self.cells = cells.map { CellBox($0, onChange: onChange) }
    }

    static func empty(type: LineType = .notation, matras: Int, onChange: (() -> Void)? = nil) -> Line {
        Line(type: type, cells: Array(repeating: "", count: matras), onChange: onChange)
    }

    /// Convenience accessor for plain string values.
    var cellTexts: [String] {
        cells.map(\.text)
    }

    enum CodingKeys: String, CodingKey { case type, cells, label }

    required init(from decoder: Decoder) throws {
        // Support both modern keyed object `{ type, cells, label? }` and legacy bare `[String]`.
        if let keyed = try? decoder.container(keyedBy: CodingKeys.self),
           keyed.contains(.cells) || keyed.contains(.type) {
            self.type = try keyed.decodeIfPresent(LineType.self, forKey: .type) ?? .notation
            let raw = try keyed.decode([String].self, forKey: .cells)
            self.cells = raw.map { CellBox($0) }
            self.label = try keyed.decodeIfPresent(String.self, forKey: .label) ?? ""
        } else {
            let unkeyed = try decoder.singleValueContainer()
            let raw = try unkeyed.decode([String].self)
            self.type = .notation
            self.cells = raw.map { CellBox($0) }
            self.label = ""
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encode(cells.map(\.text), forKey: .cells)
        if !label.isEmpty {
            try c.encode(label, forKey: .label)
        }
    }
}

@Observable
final class CompositionSection: Identifiable, Codable {
    let id = UUID()

    var name: String {
        didSet { if name != oldValue { onChange?() } }
    }

    var lines: [Line] {
        didSet {
            for line in lines where line.onChange == nil {
                line.onChange = onChange
            }
            onChange?()
        }
    }

    @ObservationIgnored var onChange: (() -> Void)? {
        didSet {
            for line in lines {
                line.onChange = onChange
            }
        }
    }

    init(name: String, lines: [Line], onChange: (() -> Void)? = nil) {
        self.name = name
        self.onChange = onChange
        self.lines = lines
        for line in lines { line.onChange = onChange }
    }

    enum CodingKeys: String, CodingKey { case name, lines }

    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.lines = try c.decodeIfPresent([Line].self, forKey: .lines) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(lines, forKey: .lines)
    }
}

@Observable
final class Composition: Codable {
    var title: String {
        didSet { if title != oldValue { notifyMutation() } }
    }
    var raga: String {
        didSet { if raga != oldValue { notifyMutation() } }
    }
    var taal: TaalID {
        didSet {
            if taal != oldValue {
                normalizeWithoutNotifying()
                notifyMutation()
            }
        }
    }
    var form: CompositionForm {
        didSet { if form != oldValue { notifyMutation() } }
    }
    var samOffset: Int {
        didSet { if samOffset != oldValue { notifyMutation() } }
    }
    var laya: String {
        didSet { if laya != oldValue { notifyMutation() } }
    }
    var bpm: String {
        didSet { if bpm != oldValue { notifyMutation() } }
    }
    var notes: String {
        didSet { if notes != oldValue { notifyMutation() } }
    }
    var sections: [CompositionSection] {
        didSet {
            attachHandlers()
            notifyMutation()
        }
    }
    /// Optional custom performance order. Empty means use `defaultPerformanceSteps()`.
    var performance: [PerformanceStep] {
        didSet { if performance != oldValue { notifyMutation() } }
    }

    /// Monotonic counter incremented on every edit (lightweight dirty/change signal).
    @ObservationIgnored private(set) var revision: UInt64 = 0

    /// Synchronous mutation hook used by LibraryWorkspace for zero-overhead autosave scheduling.
    @ObservationIgnored var onMutation: (() -> Void)?

    /// Optional UndoManager attached by the active editor window.
    @ObservationIgnored weak var undoManager: UndoManager?

    @ObservationIgnored private var suppressMutationNotifications = false

    init(
        title: String = "",
        raga: String = "",
        taal: TaalID = .teentaal,
        form: CompositionForm = .bandish,
        samOffset: Int = 1,
        laya: String = "",
        bpm: String = "",
        notes: String = "",
        sections: [CompositionSection]? = nil,
        performance: [PerformanceStep] = []
    ) {
        self.title = title
        self.raga = raga
        self.taal = taal
        self.form = form
        self.samOffset = samOffset
        self.laya = laya
        self.bpm = bpm
        self.notes = notes
        self.sections = sections ?? [
            CompositionSection(name: "स्थायी", lines: [Line.empty(type: .notation, matras: taal.matras)])
        ]
        self.performance = performance
        self.normalizeWithoutNotifying()
        self.attachHandlers()
    }

    enum CodingKeys: String, CodingKey {
        case title, raga, taal, form, samOffset, laya, bpm, notes, sections, performance
    }

    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.raga = try c.decodeIfPresent(String.self, forKey: .raga) ?? ""
        self.taal = try c.decodeIfPresent(TaalID.self, forKey: .taal) ?? .teentaal
        self.form = try c.decodeIfPresent(CompositionForm.self, forKey: .form) ?? .bandish
        self.samOffset = try c.decodeIfPresent(Int.self, forKey: .samOffset) ?? 1
        self.laya = try c.decodeIfPresent(String.self, forKey: .laya) ?? ""
        self.bpm = try c.decodeIfPresent(String.self, forKey: .bpm) ?? ""
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        self.sections = try c.decodeIfPresent([CompositionSection].self, forKey: .sections) ?? []
        self.performance = try c.decodeIfPresent([PerformanceStep].self, forKey: .performance) ?? []
        self.normalizeWithoutNotifying()
        self.attachHandlers()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(raga, forKey: .raga)
        try c.encode(taal, forKey: .taal)
        try c.encode(form, forKey: .form)
        try c.encode(samOffset, forKey: .samOffset)
        try c.encode(laya, forKey: .laya)
        try c.encode(bpm, forKey: .bpm)
        try c.encode(notes, forKey: .notes)
        try c.encode(sections, forKey: .sections)
        if !performance.isEmpty {
            try c.encode(performance, forKey: .performance)
        }
    }

    // MARK: - Mutation Plumbing

    private func notifyMutation() {
        guard !suppressMutationNotifications else { return }
        revision &+= 1
        onMutation?()
    }

    private func attachHandlers() {
        let handler: () -> Void = { [weak self] in
            self?.notifyMutation()
        }
        for section in sections {
            section.onChange = handler
        }
    }

    private func performBatch(_ body: () -> Void) {
        let wasSuppressed = suppressMutationNotifications
        suppressMutationNotifications = true
        body()
        suppressMutationNotifications = wasSuppressed
        attachHandlers()
        if !wasSuppressed {
            notifyMutation()
        }
    }

    // MARK: - Snapshot-Based Undo Support

    /// Captures a lightweight JSON snapshot before a structural edit so Cmd+Z restores exact state
    /// (including cells truncated by a taal change or deleted sections/lines).
    func withUndo(actionName: String, _ mutation: () -> Void) {
        let beforeData = try? Self.snapshotEncoder.encode(self)
        mutation()
        guard let beforeData, let um = undoManager else { return }
        um.registerUndo(withTarget: self) { target in
            target.restoreSnapshot(beforeData, actionName: actionName)
        }
        um.setActionName(actionName)
    }

    /// Undo for one cell's text. Addressed by position, because undoing a structural edit replaces the
    /// cell objects and an undo aimed at the old one would do nothing.
    func registerCellUndo(section: Int, line: Int, cell: Int, restoring text: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { target in
            guard target.sections.indices.contains(section),
                  target.sections[section].lines.indices.contains(line),
                  target.sections[section].lines[line].cells.indices.contains(cell) else { return }
            let box = target.sections[section].lines[line].cells[cell]
            target.registerCellUndo(section: section, line: line, cell: cell, restoring: box.text)
            box.text = text
        }
        um.setActionName("Edit Cell")
    }

    private func restoreSnapshot(_ data: Data, actionName: String) {
        guard let restored = try? JSONDecoder().decode(Composition.self, from: data) else { return }
        let currentData = try? Self.snapshotEncoder.encode(self)
        performBatch {
            self.title = restored.title
            self.raga = restored.raga
            self.taal = restored.taal
            self.form = restored.form
            self.samOffset = restored.samOffset
            self.laya = restored.laya
            self.bpm = restored.bpm
            self.notes = restored.notes
            self.sections = restored.sections
            self.performance = restored.performance
        }
        if let currentData, let um = undoManager {
            um.registerUndo(withTarget: self) { target in
                target.restoreSnapshot(currentData, actionName: actionName)
            }
            um.setActionName(actionName)
        }
    }

    private static let snapshotEncoder = JSONEncoder()

    // MARK: - Safe Structural Edits

    func changeTaal(to newTaal: TaalID) {
        guard newTaal != taal else { return }
        withUndo(actionName: "Change Taal") {
            self.taal = newTaal
        }
    }

    func changeForm(to newForm: CompositionForm) {
        guard newForm != form else { return }
        withUndo(actionName: "Change Form") {
            self.form = newForm
        }
    }

    func addSection(name: String? = nil) {
        let defaultName = name ?? (sections.count == 1 ? "अन्तरा" : "Section \(sections.count + 1)")
        withUndo(actionName: "Add Section") {
            let section = CompositionSection(
                name: defaultName,
                lines: [Line.empty(type: .notation, matras: taal.matras)]
            )
            self.sections.append(section)
        }
    }

    func removeSection(id: UUID) {
        guard sections.count > 1,
              let idx = sections.firstIndex(where: { $0.id == id }) else { return }
        withUndo(actionName: "Remove Section") {
            self.performBatch {
                self.sections.remove(at: idx)
                // Re-index custom performance steps so subsequent sections don't silently shift.
                if !self.performance.isEmpty {
                    self.performance = self.performance.compactMap { step in
                        if step.section == idx { return nil }
                        var adjusted = step
                        if adjusted.section > idx { adjusted.section -= 1 }
                        return adjusted
                    }
                }
            }
        }
    }

    func addLine(type: LineType, toSection sectionID: UUID) {
        guard let idx = sections.firstIndex(where: { $0.id == sectionID }) else { return }
        withUndo(actionName: type == .notation ? "Add Notation Row" : "Add Lyric Row") {
            let line = Line.empty(type: type, matras: taal.matras)
            self.sections[idx].lines.append(line)
        }
    }

    /// A row for the words, right under a line of swaras.
    func addWords(under line: Int, inSection section: Int) {
        guard sections.indices.contains(section), sections[section].lines.indices.contains(line) else { return }
        withUndo(actionName: "Add Words") {
            self.performBatch {
                self.sections[section].lines.insert(Line.empty(type: .lyric, matras: self.taal.matras), at: line + 1)
                self.performance = self.performance.map { step in
                    var step = step
                    if step.section == section && step.line > line { step.line += 1 }
                    return step
                }
            }
        }
    }

    func removeLine(id lineID: UUID, fromSection sectionID: UUID) {
        guard let sIdx = sections.firstIndex(where: { $0.id == sectionID }),
              sections[sIdx].lines.count > 1,
              let lIdx = sections[sIdx].lines.firstIndex(where: { $0.id == lineID }) else { return }
        withUndo(actionName: "Remove Row") {
            self.performBatch {
                self.sections[sIdx].lines.remove(at: lIdx)
                if !self.performance.isEmpty {
                    self.performance = self.performance.compactMap { step in
                        if step.section == sIdx {
                            if step.line == lIdx { return nil }
                            var adjusted = step
                            if adjusted.line > lIdx { adjusted.line -= 1 }
                            return adjusted
                        }
                        return step
                    }
                }
            }
        }
    }

    // MARK: - Normalization

    func normalize() {
        normalizeWithoutNotifying()
        attachHandlers()
    }

    private func normalizeWithoutNotifying() {
        let wasSuppressed = suppressMutationNotifications
        suppressMutationNotifications = true
        defer { suppressMutationNotifications = wasSuppressed }

        let m = taal.matras
        if sections.isEmpty {
            sections = [CompositionSection(name: "स्थायी", lines: [Line.empty(type: .notation, matras: m)])]
        }
        for section in sections {
            if section.lines.isEmpty {
                section.lines = [Line.empty(type: .notation, matras: m)]
            }
            for line in section.lines {
                if line.cells.count < m {
                    line.cells.append(contentsOf: (0..<(m - line.cells.count)).map { _ in CellBox("") })
                } else if line.cells.count > m {
                    line.cells = Array(line.cells.prefix(m))
                }
            }
        }
    }

    // MARK: - Places on the page

    /// One line of the page, by position.
    struct Row: Hashable, Sendable {
        let section: Int
        let line: Int
    }

    /// Every line of one kind, from the top of the page to the bottom.
    func rows(of type: LineType) -> [Row] {
        sections.indices.flatMap { s in
            sections[s].lines.indices.filter { sections[s].lines[$0].type == type }.map { Row(section: s, line: $0) }
        }
    }

    /// The step that first plays a line. Nil for one that the playing order leaves out.
    func step(playing row: Row) -> Int? {
        performanceUnits().first { $0.section == row.section && $0.line == row.line }?.stepIndex
    }

    /// The line that a step plays.
    func row(ofStep step: Int) -> Row? {
        performanceUnits().first { $0.stepIndex == step }.map { Row(section: $0.section, line: $0.line) }
    }

    /// Where a cell first comes in the music, in matras from its start.
    func matra(of cell: Int, in row: Row) -> Int? {
        performanceUnits().firstIndex { $0.section == row.section && $0.line == row.line }.map { $0 * taal.matras + cell }
    }

    // MARK: - Performance Order

    /// First notation line of the first section that has one.
    var mukhda: (section: Int, line: Int)? {
        for (si, section) in sections.enumerated() {
            if let li = section.lines.firstIndex(where: { $0.type == .notation }) {
                return (si, li)
            }
        }
        return nil
    }

    /// Standard Hindustani concert progression:
    /// Each section's opening line ×2, remaining lines ×1, returning to the mukhda ×1 at the end of each section
    /// (skipping a redundant trailing mukhda return when a section consists solely of the mukhda itself).
    func defaultPerformanceSteps() -> [PerformanceStep] {
        guard let mukhda = mukhda else { return [] }
        var steps: [PerformanceStep] = []
        for (si, section) in sections.enumerated() {
            let notationLines = section.lines.indices.filter { section.lines[$0].type == .notation }
            guard let first = notationLines.first else { continue }
            steps.append(PerformanceStep(section: si, line: first, repeats: 2))
            for li in notationLines.dropFirst() {
                steps.append(PerformanceStep(section: si, line: li, repeats: 1))
            }
            // Return to mukhda unless this section only had the mukhda line itself.
            let isOnlyMukhda = (si == mukhda.section && notationLines.count == 1 && first == mukhda.line)
            if !isOnlyMukhda {
                steps.append(PerformanceStep(section: mukhda.section, line: mukhda.line, repeats: 1))
            }
        }
        return steps
    }

    /// Valid custom steps if present, otherwise `defaultPerformanceSteps()`.
    func effectivePerformanceSteps() -> [PerformanceStep] {
        let valid = performance.filter {
            sections.indices.contains($0.section)
                && sections[$0.section].lines.indices.contains($0.line)
                && sections[$0.section].lines[$0.line].type == .notation
        }
        return valid.isEmpty ? defaultPerformanceSteps() : valid
    }

    /// Single source of truth for playback and Now Playing rows.
    struct PerformanceUnit: Equatable, Sendable {
        let stepIndex: Int
        let section: Int
        let line: Int
    }

    func performanceUnits() -> [PerformanceUnit] {
        var units: [PerformanceUnit] = []
        if form.isStructured {
            for (stepIndex, step) in effectivePerformanceSteps().enumerated() {
                for _ in 0..<max(1, step.repeats) {
                    units.append(PerformanceUnit(stepIndex: stepIndex, section: step.section, line: step.line))
                }
            }
        } else {
            var stepIndex = 0
            for (si, section) in sections.enumerated() {
                for (li, line) in section.lines.enumerated() where line.type == .notation {
                    units.append(PerformanceUnit(stepIndex: stepIndex, section: si, line: li))
                    stepIndex += 1
                }
            }
        }
        return units
    }
}
