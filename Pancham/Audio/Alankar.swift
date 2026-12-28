import Foundation

/// A practice pattern, written as its aaroh. The avroh is the mirror image: Sa for high Sa, Re for Ni, and so on.
struct Alankar: Sendable {
    /// How it begins, as it is said.
    let name: String
    /// The aaroh, in passes over the saptak. Most alankars take one; the first grows its phrase pass by pass.
    fileprivate let passes: [[Phrase]]

    /// Steps of the saptak above Sa, one per matra. Nil holds the note before it.
    fileprivate typealias Phrase = [Int?]

    /// Phrases that each repeat `shape` a step further up, for as long as they stay within `top`.
    private static func climb(_ shape: Phrase, top: Int = 7) -> [Phrase] {
        let highest = shape.compactMap { $0 }.max() ?? 0
        return (0...(top - highest)).map { step in shape.map { $0.map { $0 + step } } }
    }

    /// The order of practice.
    static let all: [Alankar] = [
        Alankar(name: "Sa Re, Sa Re Ga, Sa Re Ga Ma", passes: (2...8).map { climb(Array(0..<$0)) }),
        Alankar(name: "Sa Ga, Re Ma, Ga Pa", passes: [climb([0, 2])]),
        Alankar(name: "Sa Re, Sa Ga, Sa Ma", passes: [(1...7).map { [0, $0] }]),
        Alankar(name: "Sa Re Sa, Sa Re Ga Re Sa", passes: [(1...7).map { Array(0...$0) + (0..<$0).reversed() }]),
        Alankar(name: "Ga Re Sa, Ma Ga Re", passes: [climb([2, 1, 0])]),
        Alankar(name: "Sa Ni Re Sa, Re Sa Ga Re", passes: [climb([0, -1, 1, 0], top: 8)]),
        // Three times round and home, held so that every phrase fills a cycle.
        Alankar(name: "Sa Ni Sa Re, three times", passes: [climb([0, -1, 0, 1, 0, -1, 0, 1, 0, -1, 0, 1, 0, nil, nil, nil], top: 8)]),
        Alankar(name: "Sa Re Ga Ma, Re Ga Ma Sa", passes: [[0, 4].flatMap { low in
            (0..<4).map { turn in (0..<4).map { low + ($0 + turn) % 4 } }
        }]),
        Alankar(name: "Sa Re Ga Sa Re Ga Ma", passes: [climb([0, 1, 2, 0, 1, 2, 3])]),
        Alankar(name: "Sa Sa, Re Re, Ga Ga", passes: [climb([0, 0])]),
        Alankar(name: "Sa Ma, Re Pa, Ga Dha", passes: [climb([0, 3])]),
        Alankar(name: "Sa Ga Re Sa, Re Ma Ga Re", passes: [climb([0, 2, 1, 0])]),
    ]
}

/// One pass of an alankar in one direction. The phrases run on without a break, one note to a matra, and the rest
/// comes at the end: up to the next group of four, so that the next pass opens on the first beat of one.
struct AlankarPass: Sendable {
    /// What is sung: the names of the notes, or "aa".
    enum Voice: String, CaseIterable, Sendable {
        case swar, aakar
    }

    enum Direction: String, CaseIterable, Sendable {
        case aaroh, avroh
    }

    /// Its place in `Alankar.all`.
    let alankar: Int
    let voice: Voice
    let direction: Direction
    /// Notes as a notation writes them, one per matra.
    let phrases: [[String]]
    let rests: Int
    /// The matra it starts at, counted from the first sam.
    let start: Int

    var sung: Int { phrases.reduce(0) { $0 + $1.count } }
    var beats: Int { sung + rests }
}

/// Every alankar in turn: aaroh and avroh in swar, then both again in aakar. Where the phrase grows, each length goes up
/// and comes down before the next.
enum AlankarSession {
    static let bpm = 80
    /// The wait between an aaroh and its avroh, and before the aakar or the next alankar.
    static let wait = 4

    static let passes: [AlankarPass] = {
        var passes: [AlankarPass] = []
        var start = 0
        for (index, alankar) in Alankar.all.enumerated() {
            for voice in AlankarPass.Voice.allCases {
                for (number, phrases) in alankar.passes.enumerated() {
                    for direction in AlankarPass.Direction.allCases {
                        let written = phrases.map { $0.map { note($0, direction) } }
                        let sung = written.reduce(0) { $0 + $1.count }
                        // Only the way from an avroh to the next, longer phrase goes without the wait.
                        let growsOn = direction == .avroh && number < alankar.passes.count - 1
                        let rests = (4 - sung % 4) % 4 + (growsOn ? 0 : wait)
                        passes.append(AlankarPass(alankar: index, voice: voice, direction: direction,
                                                  phrases: written, rests: rests, start: start))
                        start += sung + rests
                    }
                }
            }
        }
        return passes
    }()

    /// The whole session as one notation. Rests at the end fill its last cycle.
    static func composition() -> Composition {
        let taal = TaalID.teentaal
        var cells = passes.flatMap { $0.phrases.flatMap { $0 } + Array(repeating: "", count: $0.rests) }
        while !cells.count.isMultiple(of: taal.matras) { cells.append("") }
        let lines = stride(from: 0, to: cells.count, by: taal.matras).map { start in
            Line(cells: Array(cells[start..<(start + taal.matras)]))
        }
        return Composition(title: "Alankars", taal: taal, bpm: "\(bpm)", sections: [CompositionSection(name: "", lines: lines)])
    }

    /// The pass that a matra of the session belongs to.
    static func index(atMatra matra: Int) -> Int {
        passes.lastIndex { $0.start <= matra } ?? 0
    }

    static func firstPass(of alankar: Int, _ voice: AlankarPass.Voice = .swar, _ direction: AlankarPass.Direction = .aaroh) -> Int {
        passes.firstIndex { $0.alankar == alankar && $0.voice == voice && $0.direction == direction } ?? 0
    }

    private static func note(_ step: Int?, _ direction: AlankarPass.Direction) -> String {
        guard let step else { return "-" }
        // From the Ni below Sa up to the Re above high Sa.
        return [".N", "S", "R", "G", "M", "P", "D", "N", "^S", "^R"][(direction == .aaroh ? step : 7 - step) + 1]
    }
}
