import Foundation

/// Which recorded tanpura loop plays for a Sa and first string, and how fast.
///
/// The loops come from one instrument prepared at two pitches, C#3 and G3 (`Tools/build_tanpura.py`).
/// Playing a loop faster to raise it also hurries the plucks, so each covers only a few semitones.
/// A Sa above `highestSa` uses the tanpura an octave below, as a real one would be.
struct TanpuraTuning: Equatable {
    enum FirstString: String, CaseIterable, Identifiable, Sendable {
        case pa = "Pa"
        case ma = "Ma"
        case ni = "Ni"
        var id: String { rawValue }
    }

    static let highestSa = 58

    let firstString: FirstString
    /// MIDI note of the two middle strings.
    let sa: Int

    init(tonicMidi: Int, firstString: FirstString) {
        self.firstString = firstString
        var sa = tonicMidi
        while sa > Self.highestSa { sa -= 12 }
        self.sa = sa
    }

    /// MIDI note of Sa in the loop as recorded.
    var recordedSa: Int { sa <= 52 ? 49 : 55 }
    var loopName: String { "tanpura-\(firstString.rawValue.lowercased())-\(recordedSa)" }
    var rate: Double { pow(2, Double(sa - recordedSa) / 12) }
}
