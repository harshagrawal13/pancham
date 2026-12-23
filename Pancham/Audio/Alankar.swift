import Foundation

/// One pass over the saptak in one direction, in phrases of `length` notes that each start a step further on:
/// S R G, R G M, … up to high Sa for the aaroh, and the mirror image for the avroh.
///
/// Every note is one matra, and the phrases run on without a break. Only after the last one is there a rest, up
/// to the next group of four, so that the Sa opening the next pass falls on the first beat of a group.
struct Alankar: Identifiable, Hashable, Sendable {
    enum Direction: String, CaseIterable, Sendable {
        case aaroh, avroh
    }

    let direction: Direction
    let length: Int

    static let bpm = 80
    /// The order of practice: every aaroh, from pairs up to the whole saptak, and only then every avroh.
    static let all = Direction.allCases.flatMap { direction in
        (2...8).map { Alankar(direction: direction, length: $0) }
    }

    private static let saptak = ["S", "R", "G", "M", "P", "D", "N", "^S"]

    var id: Self { self }

    private var scale: [String] {
        direction == .aaroh ? Self.saptak : Self.saptak.reversed()
    }

    /// The first phrase, as in "S R G".
    var opening: String {
        scale.prefix(length).joined(separator: " ").replacingOccurrences(of: "^S", with: "S\u{307}")
    }

    /// One note per matra. Empty strings are rests.
    var beats: [String] {
        let scale = scale
        var beats = (0...(scale.count - length)).flatMap { scale[$0..<($0 + length)] }
        while !beats.count.isMultiple(of: 4) { beats.append("") }
        return beats
    }

    /// The matra each alankar in `all` starts at, counted from the first sam.
    static let starts: [Int] = all.indices.map { index in
        all[..<index].reduce(0) { $0 + $1.beats.count }
    }

    /// The whole practice as one notation, with the words under the notes marking each start and the rests. It
    /// fills whole cycles of Teentaal, so it can repeat from sam.
    static func composition() -> Composition {
        let taal = TaalID.teentaal
        let notes = all.flatMap(\.beats)
        var words = notes.map { $0.isEmpty ? "rest" : "" }
        for (alankar, start) in zip(all, starts) { words[start] = alankar.direction.rawValue }
        let lines = stride(from: 0, to: notes.count, by: taal.matras).flatMap { start in
            let row = start..<(start + taal.matras)
            return [Line(cells: Array(notes[row])), Line(type: .lyric, cells: Array(words[row]))]
        }
        return Composition(title: "Alankars", taal: taal, bpm: "\(bpm)", sections: [
            CompositionSection(name: "Every aaroh, then every avroh", lines: lines),
        ])
    }
}
