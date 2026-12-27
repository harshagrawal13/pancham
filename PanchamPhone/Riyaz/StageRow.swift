import Foundation

/// The notes that stand side by side on a phone. Long phrases take two rows, and short ones share a row, so that the
/// notes stay large enough to read from a harmonium's distance.
struct StageRow: Equatable {
    /// The beat of the pass that it begins on.
    let start: Int
    var notes: [String]
    /// Where a phrase begins inside the row, which leaves a little space before it.
    var breaks: [Int] = []

    var beats: Range<Int> { start..<(start + notes.count) }

    private static let widest = 8
    /// Phrases only share a row up to here.
    private static let shared = 6

    static func rows(of phrases: [[String]]) -> [StageRow] {
        var rows: [StageRow] = [], start = 0
        for phrase in phrases {
            if let last = rows.last, last.notes.count + phrase.count <= shared {
                rows[rows.count - 1].breaks.append(last.notes.count)
                rows[rows.count - 1].notes += phrase
            } else {
                let parts = (phrase.count + widest - 1) / widest
                var rest = phrase[...]
                for part in 0..<parts {
                    let count = (rest.count + parts - part - 1) / (parts - part)
                    rows.append(StageRow(start: start + phrase.count - rest.count, notes: Array(rest.prefix(count))))
                    rest = rest.dropFirst(count)
                }
            }
            start += phrase.count
        }
        return rows
    }
}
