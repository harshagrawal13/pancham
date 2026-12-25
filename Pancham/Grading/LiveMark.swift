import Foundation

/// What the singer is shown about a note just sung: whether it landed in tune. How it was reached and held is left
/// for the breakdown.
enum LiveMark: Equatable, Sendable {
    case inTune, low, high
    /// Settled nearer another swar.
    case missed

    /// Cents either side of the note that still count as in tune.
    private static let tolerance = 30.0

    /// Nil when the note wasn't heard clearly, which says nothing about the singer.
    init?(_ judged: JudgedNote) {
        switch judged.outcome {
        case .unheard: return nil
        case .missed: self = .missed
        case .sung(let centre, _, _):
            let off = InTune.distance(centre, from: judged.note.swar)
            self = abs(off) <= Self.tolerance ? .inTune : off < 0 ? .low : .high
        }
    }
}

/// The marks of the notes sung so far, each under the matra it starts on.
struct LiveMarks: Equatable, Sendable {
    /// Each look covers this much, as the breakdown's do: with less, the app's own sound can't be told from the singer.
    static let window = 30.0
    /// And with less than this it isn't tried.
    static let least = 6.0
    /// The end of a note reaches the ear, the singer and the microphone this much later.
    static let delay = 0.25
    /// A later look knows more about the notes just sung. Those before them stay as they were shown.
    private static let settling = 4
    /// This many notes in a row with nothing heard is more than a breath.
    private static let quiet = 8

    private var marks: [Int: LiveMark] = [:]
    /// The notes judged one after another without hearing the singer.
    private(set) var unheard = 0
    private var newest = -1

    subscript(matra: Int) -> LiveMark? { marks[matra] }

    var isHearing: Bool { !marks.isEmpty && unheard < Self.quiet }
    var isDeaf: Bool { unheard >= Self.quiet }

    /// The music goes on from `matra`: what was sung there before no longer counts.
    mutating func begin(at matra: Int) {
        marks = marks.filter { $0.key < matra }
        newest = matra - 1
        unheard = 0
    }

    mutating func add(_ judged: [JudgedNote]) {
        guard let last = judged.last?.note.start else { return }
        for note in judged where note.note.start > min(newest, last - Self.settling) {
            let at = note.note.start, mark = LiveMark(note)
            if let mark { marks[at] = mark }
            if at > newest { unheard = mark == nil ? unheard + 1 : 0 }
        }
        newest = max(newest, last)
    }
}
