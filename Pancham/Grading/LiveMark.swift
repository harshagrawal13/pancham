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
    /// One note as it was last heard.
    struct Look: Sendable {
        let start: Int
        /// Nil when it wasn't heard clearly, or when it is too early to say.
        let mark: LiveMark?
        /// Whether its time is up, so that silence means it wasn't sung.
        let isOver: Bool
    }

    /// This many notes in a row with nothing heard is more than a breath.
    private static let quiet = 8

    private var marks: [Int: LiveMark] = [:]
    /// The notes gone by one after another without hearing the singer.
    private var unheard = 0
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

    /// A later look knows more about the notes it covers.
    mutating func add(_ looks: [Look]) {
        for look in looks {
            marks[look.start] = look.mark
            if look.mark != nil {
                unheard = 0
            } else if look.isOver, look.start > newest {
                unheard += 1
            }
            if look.isOver { newest = max(newest, look.start) }
        }
    }
}
