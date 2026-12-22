import Foundation

/// One practice pattern: a phrase of `length` notes climbs the saptak a step at a time up to high Sa, and only
/// then does its mirror image come back down.
///
/// Every note is one matra of Teentaal. A phrase that ends inside a group of four rests until the next group
/// starts, and the whole pattern comes back to sam. Pairs run straight on, because two of them fill a group.
struct Alankar: Identifiable, Sendable {
    let length: Int

    static let all = (2...8).map(Alankar.init(length:))
    static let bpm = 80

    private static let saptak = ["S", "R", "G", "M", "P", "D", "N", "^S"]

    var id: Int { length }
    var name: String { "Alankar \(length - 1)" }
    /// The first phrase, as in "S R G".
    var opening: String { Self.saptak.prefix(length).joined(separator: " ").replacingOccurrences(of: "^S", with: "S\u{307}") }

    /// The aaroh, one note per matra. Empty strings are rests.
    var aaroh: [String] { Self.beats(Self.saptak, length: length) }
    var avroh: [String] { Self.beats(Self.saptak.reversed(), length: length) }

    private static func beats(_ scale: [String], length: Int) -> [String] {
        var beats: [String] = []
        for start in 0...(scale.count - length) {
            beats += scale[start..<(start + length)]
            if length > 2 { beats.rest(untilMultipleOf: 4) }
        }
        beats.rest(untilMultipleOf: 8)      // so the avroh starts on sam or khali, and the two together end at sam
        return beats
    }

    /// The pattern as a notation, with the words under the notes marking where each half starts and the rests.
    func composition() -> Composition {
        let taal = TaalID.teentaal
        let notes = aaroh + avroh
        var words = notes.map { $0.isEmpty ? "rest" : "" }
        words[0] = "aaroh"
        words[aaroh.count] = "avroh"
        let lines = stride(from: 0, to: notes.count, by: taal.matras).flatMap { start in
            let row = start..<(start + taal.matras)
            return [Line(cells: Array(notes[row])), Line(type: .lyric, cells: Array(words[row]))]
        }
        return Composition(title: name, taal: taal, bpm: "\(Self.bpm)", sections: [
            CompositionSection(name: opening, lines: lines),
        ])
    }
}

private extension [String] {
    mutating func rest(untilMultipleOf group: Int) {
        while !count.isMultiple(of: group) { append("") }
    }
}
