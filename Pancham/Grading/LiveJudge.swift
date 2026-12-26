import Foundation

/// Judges the last few seconds over and over, with the same ears as the breakdown.
struct LiveJudge {
    /// Enough to hear how the app's own sound reaches the microphone.
    static let window = 10.0
    private static let shortest = 2.5

    /// What the room and the app's sound leave behind when nobody sings, from the quietest moment so far. Ten
    /// seconds of steady singing have no such moment in them.
    private var quiet = PitchTrack.Quiet(room: 1e-5, leak: 0.05)

    /// The notes of the last few matras, the one still being sung among them. Nil when it is too early to say anything.
    mutating func listen(to recorded: RecordedStretch, until now: Double, sa: Int) -> [LiveMarks.Look]? {
        let played = recorded.played, matra = played.matra
        let from = max(now - Self.window, played.origin + Double(played.matras.lowerBound) * matra)
        guard now - from >= Self.shortest else { return nil }
        let count = Int((now - from) * EchoCanceller.sampleRate)
        // Without the app's own sound to take out, the sitar would be taken for the singer.
        let sound = EchoCanceller.cancel(recording: recorded.voice.aligned(from: from, count: count),
                                         played: recorded.sound.aligned(from: from, count: count), piece: Self.window * 2)
        let track = PitchTrack(sound, quiet: quiet)
        quiet = quiet.updated(with: track.quiet)

        let first = Int(((from - played.origin) / matra - 1e-3).rounded(.up)), here = (now - played.origin) / matra
        guard Int(here) >= first else { return nil }
        let stretch = PlayedStretch(origin: played.origin - from, bpm: played.bpm, matras: first..<(Int(here) + 1))
        let judged = NoteJudge.judge(track, sa: sa, stretch: stretch, until: now - from)
        let isHeard = judged.map { if case .unheard = $0.outcome { false } else { true } }
        return judged.indices.compactMap { i in
            let note = judged[i].note, end = Double(note.start + note.matras)
            guard here - end < 2 else { return nil }          // settled already
            // A scrap of the sitar may pass for one note. Someone who sings is heard in the notes around it too.
            let around = isHeard[max(0, i - 4)..<min(judged.count, i + 2)].filter { $0 }.count
            var mark = around >= 3 ? LiveMark(judged[i]) : nil
            // Halfway into a note the voice may still be on its way. That it has arrived can be said at once.
            if mark != .inTune, here < end - 0.35 { mark = nil }
            // The singer comes in a little after the app, so the note isn't over when its matra is.
            return .init(start: note.start, mark: mark, isOver: here > end + 0.7)
        }
    }
}
