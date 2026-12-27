import Foundation

/// A stretch of the session played without a break: which notes sounded, and when the singer heard them.
struct PlayedStretch: Sendable {
    /// Seconds into the pitch track at which matra 0 of the session was heard, or would have been.
    let origin: Double
    let bpm: Double
    /// The matras that were played from start to finish.
    let matras: Range<Int>

    var matra: Double { 60 / bpm }
}

/// What the singer did with one note.
struct JudgedNote: Sendable {
    enum Fault: String, Sendable, Codable {
        /// Stopped short and slid the rest of the way.
        case slide
        /// Went past and came back.
        case overshoot
        /// Went both sides of it before settling.
        case search
    }

    struct Arrival: Sendable {
        /// 0 to 100.
        let score: Double
        /// Nil when the note was reached directly.
        let fault: Fault?
        /// Seconds spent getting there beyond what a direct move takes.
        let late: Double
    }

    struct Hold: Sendable {
        /// 0 to 100.
        let score: Double
        /// Cents either side of the note.
        let wobble: Double
        /// Cents from the start of the note to its end. Negative when it sank.
        let drift: Double
    }

    enum Outcome: Sendable {
        /// `centre` is where the note settled, in cents from its written pitch. A note sung twice has no arrival
        /// the second time, and one too short to show it has no hold.
        case sung(centre: Double, arrival: Arrival?, hold: Hold?)
        /// Settled nearer another swar.
        case missed
        /// Not heard well enough to judge fairly.
        case unheard
    }

    let note: SungNote
    let bpm: Double
    let outcome: Outcome
}

/// Listens to each note the way a teacher does: first how it was reached, then how it was held.
///
/// The arrival is measured against the pitch the singer settled on, so being a little flat all through isn't
/// mistaken for sliding in; where the note settled is judged apart.
enum NoteJudge {
    /// Notes shorter than this are over before there is anything to hear.
    static let shortestNote = 0.25
    private static let step = PitchTrack.step

    /// `until` is where the track ends when the last note is still being sung.
    static func judge(_ track: PitchTrack, sa: Int, stretch: PlayedStretch, until: Double = .infinity) -> [JudgedNote] {
        var notes = AlankarSession.notes.filter {
            stretch.matras.contains($0.start) && stretch.matras.contains($0.start + $0.matras - 1)
        }
        // Music that starts in the middle of a phrase gives no chance to be ready for its first note.
        if notes.first?.previous != nil { notes.removeFirst() }
        guard !notes.isEmpty else { return [] }
        let line = smoothed(track.pitches).map { $0.map { $0 - Double(sa) } }
        let starts = notes.map { stretch.origin + Double($0.start) * stretch.matra }
        guard stretch.matra >= shortestNote, let (lag, octave) = alignment(line, notes, starts, stretch.matra) else {
            return notes.map { JudgedNote(note: $0, bpm: stretch.bpm, outcome: .unheard) }
        }
        let voice = line.map { $0.map { $0 - Double(octave) } }

        // Where each note really began, then the singer's usual delay from that, then once more with it.
        var onsets: [Double?] = []
        var usual = lag
        for _ in 0..<2 {
            onsets = notes.indices.map { onset(voice, notes, $0, at: starts[$0] + usual, matra: stretch.matra) }
            let delays = zip(onsets, starts).compactMap { onset, start in onset.map { $0 - start } }.sorted()
            if !delays.isEmpty { usual = delays[delays.count / 2] }
        }

        var judged = notes.indices.map { i -> JudgedNote in
            guard let begin = onsets[i] else { return JudgedNote(note: notes[i], bpm: stretch.bpm, outcome: .unheard) }
            let due = min(until, starts[i] + usual + Double(notes[i].matras) * stretch.matra)
            let isLast = i + 1 == notes.count || notes[i + 1].previous == nil
            let end = isLast ? due : (onsets[i + 1] ?? due)
            return JudgedNote(note: notes[i], bpm: stretch.bpm, outcome: outcome(voice, notes[i], from: begin, to: end))
        }

        // Someone who sings other notes than these for a whole pass has lost the place, or is practising something else.
        for pass in Set(notes.map(\.pass)) {
            let own = judged.indices.filter { judged[$0].note.pass == pass }
            let missed = own.filter { if case .missed = judged[$0].outcome { true } else { false } }.count
            let sung = own.filter { if case .sung = judged[$0].outcome { true } else { false } }.count
            if missed >= 6, missed > sung {
                for i in own { judged[i] = JudgedNote(note: judged[i].note, bpm: stretch.bpm, outcome: .unheard) }
            }
        }
        return judged
    }

    // MARK: - Finding the notes

    /// How long after the sitar the singer sings, and in which octave. Nil when hardly anything matches the notes.
    private static func alignment(_ line: [Double?], _ notes: [SungNote], _ starts: [Double], _ matra: Double) -> (Double, Int)? {
        var best = (score: 0.0, lag: 0.0, octave: 0)
        for octave in [0, -12, 12, -24] {
            for lag in stride(from: -0.1, through: min(0.5, matra * 0.7), by: 0.02) {
                var hits = 0, heard = 0
                for (note, start) in zip(notes, starts) {
                    for t in index(start + lag + matra * 0.4)..<index(start + lag + matra * 0.85) where line.indices.contains(t) {
                        guard let pitch = line[t] else { continue }
                        heard += 1
                        if abs(pitch - Double(note.swar + octave)) < 0.7 { hits += 1 }
                    }
                }
                guard heard > 0 else { continue }
                let score = Double(hits) / Double(max(heard, 40)) - 0.1 * abs(lag)
                if score > best.score { best = (score, lag, octave) }
            }
        }
        return best.score > 0.3 ? (best.lag, best.octave) : nil
    }

    /// The moment the voice leaves the note before for this one, or begins to sound after a rest.
    private static func onset(_ voice: [Double?], _ notes: [SungNote], _ i: Int, at expected: Double, matra: Double) -> Double? {
        let from = max(0, index(expected - matra * 0.45)), to = min(voice.count, index(expected + matra * 0.55))
        guard from < to else { return nil }
        let target = Double(notes[i].swar)

        guard let previous = notes[i].previous, i > 0 else {
            // A breath or a click isn't the note: it has to go on for a while.
            let start: Int? = (from..<to).first { (t: Int) -> Bool in
                t + 6 <= voice.count && voice[t..<(t + 6)].allSatisfy { $0 != nil }
            }
            guard let start else { return nil }
            return Double(start) * step
        }
        if previous == notes[i].swar {
            // The same note again: a gap in the voice shows it, or nothing does.
            // The recording may end before it, when it is only just being sung.
            let near = (index(expected - matra * 0.2)..<index(expected + matra * 0.25)).clamped(to: from..<to)
            let gap = near.last { $0 > 0 && voice[$0] != nil && voice[$0 - 1] == nil }
            return gap.map { Double($0) * step } ?? expected
        }

        // The cut that best leaves the old note before it and the new one after it.
        func misfit(_ t: Int, _ note: Double) -> Double { voice[t].map { min(3, abs($0 - note)) } ?? 0 }
        let before = Double(previous)
        var cost = (from..<to).reduce(0) { $0 + misfit($1, target) }
        var best = (cost: cost, at: from)
        for t in from..<to {
            cost += misfit(t, before) - misfit(t, target)
            if cost <= best.cost + 1e-9 { best = (cost, t + 1) }
        }
        return (best.at..<to).first { voice[$0] != nil }.map { Double($0) * step }
    }

    // MARK: - Judging one

    private static func outcome(_ voice: [Double?], _ note: SungNote, from begin: Double, to end: Double) -> JudgedNote.Outcome {
        let from = index(begin), to = min(voice.count, index(end)), length = to - from
        guard length >= Int(0.2 / step) else { return .unheard }

        // The last moments belong to the move to the next note.
        let trimmed = to - min(Int(0.08 / step), length * 3 / 20)
        let late = (from + length / 2)..<trimmed
        let settled = late.compactMap { voice[$0] }
        let heard = (from..<to).filter { voice[$0] != nil }.count
        guard settled.count * 2 >= late.count, settled.count >= 6, heard * 2 >= length else { return .unheard }

        let centre = median(settled)
        let off = centre - Double(note.swar)
        if abs(abs(off) - 12) < 0.7 { return .unheard }         // an octave away: the detector's mistake, or a tired voice's choice
        guard abs(off) < 0.7 else { return .missed }

        // A voice that wobbles all the way through isn't still looking for the note.
        let restless = median(settled.map { abs($0 - centre) }) * 1.48
        let tolerance = min(0.6, max(0.35, 2.2 * restless))
        let search = from..<(from + length * 13 / 20)
        let away = search.filter { t in
            guard let pitch = voice[t], abs(pitch - centre) > tolerance else { return false }
            return [t - 1, t + 1].contains { search.contains($0) && abs((voice[$0] ?? centre) - centre) > tolerance }
        }
        let arrived = (away.last ?? from - 1) + 1

        let landed = median(voice[arrived..<trimmed].compactMap { $0 }) - Double(note.swar)
        return .sung(centre: landed * 100,
                     arrival: note.previous == note.swar ? nil
                         : arrival(voice, note, centre, tolerance, from: departure(voice, note, from), arrived, away, length),
                     hold: hold(voice, arrived..<trimmed))
    }

    /// When the voice let go of the note before: a slow slide begins well ahead of the halfway point.
    private static func departure(_ voice: [Double?], _ note: SungNote, _ onset: Int) -> Int {
        guard note.previous != nil else { return onset }
        let before = (max(0, onset - Int(0.3 / step))..<max(0, onset - Int(0.12 / step))).compactMap { voice[$0] }
        guard before.count >= 6 else { return onset }
        let left = median(before)
        var t = onset
        while t > 0, onset - t < Int(0.25 / step), let pitch = voice[t - 1], abs(pitch - left) > 0.35 { t -= 1 }
        return t
    }

    private static func arrival(_ voice: [Double?], _ note: SungNote, _ centre: Double, _ tolerance: Double,
                                from: Int, _ arrived: Int, _ away: [Int], _ length: Int) -> JudgedNote.Arrival {
        let interval = Double(note.swar - (note.previous ?? note.swar))
        let upward = interval >= 0
        // A direct move takes a moment too, longer for a wide one, and a consonant bends the voice as it opens.
        let allowed = (note.voice == .swar ? 0.10 : 0.085) + 0.006 * abs(interval)
        let late = max(0, Double(arrived - from) * step - allowed)

        // Past the note is in the direction of travel. A move is only past once it has been through.
        let past = away.map { (upward ? 1 : -1) * (voice[$0]! - centre) }
        let beyond = past.max() ?? 0
        var score = 100 * (1 - late / min(0.18, 0.3 * Double(length) * step))
        if beyond > 0.5 { score -= min(40, (beyond - 0.5) * 60) }
        score = min(100, max(0, score))
        guard score < 75 else { return .init(score: score, fault: nil, late: late) }

        let sides = past.map { $0 > 0 }
        let turns = zip(sides, sides.dropFirst()).filter { $0 != $1 }.count
        let far = past.filter { $0 > 0 }.reduce(0, +), short = -past.filter { $0 < 0 }.reduce(0, +)
        let fault: JudgedNote.Fault = turns >= 2 ? .search : far > short ? .overshoot : .slide
        return .init(score: score, fault: fault, late: late)
    }

    private static func hold(_ voice: [Double?], _ range: Range<Int>) -> JudgedNote.Hold? {
        let points = range.compactMap { t in voice[t].map { (Double(t - range.lowerBound) * step, $0 * 100) } }
        guard points.count >= Int(0.2 / step) else { return nil }
        let n = Double(points.count)
        let meanT = points.reduce(0) { $0 + $1.0 } / n, meanP = points.reduce(0) { $0 + $1.1 } / n
        let spread = points.reduce(0) { $0 + ($1.0 - meanT) * ($1.0 - meanT) }
        let slope = points.reduce(0) { $0 + ($1.0 - meanT) * ($1.1 - meanP) } / spread
        let left = points.map { abs($0.1 - meanP - slope * ($0.0 - meanT)) }
        let wobble = (left.reduce(0) { $0 + $1 * $1 } / n).squareRoot()
        let drift = slope * (points.last!.0 - points[0].0)
        return .init(score: min(Scale.score(wobble, best: 12, worst: 50), Scale.score(abs(drift), best: 18, worst: 80)),
                     wobble: wobble, drift: drift)
    }

    // MARK: - Parts

    /// Takes out single stray readings.
    private static func smoothed(_ line: [Double?]) -> [Double?] {
        line.indices.map { t in
            guard let now = line[t], t > 0, t + 1 < line.count, let a = line[t - 1], let b = line[t + 1] else { return line[t] }
            return max(min(a, now), min(max(a, now), b))
        }
    }

    private static func index(_ time: Double) -> Int { Int((time / step).rounded()) }
}

enum Scale {
    /// 100 at `best` or better, falling to 0 at `worst`.
    static func score(_ value: Double, best: Double, worst: Double) -> Double {
        min(100, max(0, 100 * (worst - value) / (worst - best)))
    }
}

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    let middle = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
}
