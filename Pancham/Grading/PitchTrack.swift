import Accelerate
import Foundation

/// The singer's pitch every hundredth of a second, as a MIDI note with a fraction. Nil where nobody can be heard
/// singing: silence, breaths, unvoiced consonants, and moments when the app's own sound was too loud to be sure.
struct PitchTrack: Sendable {
    static let step = 0.01

    /// The quietest moments: they show the room, and how much of the app's sound was left in.
    struct Quiet: Sendable {
        var room = Float.infinity
        /// What is left of the app's sound, as a share of what was taken out.
        var leak = Float.infinity

        /// The quieter of the two. It is slowly forgotten, because rooms and volumes change.
        func updated(with other: Quiet) -> Quiet {
            Quiet(room: min(room * 1.01, other.room), leak: min(leak * 1.01, other.leak))
        }
    }

    var pitches: [Double?]
    private(set) var quiet = Quiet()

    private static let hop = Int(EchoCanceller.sampleRate * step)
    /// Short, so that a slide into a note isn't blurred into the note.
    private static let window = 400
    private static let shortest = 16                                       // 1000 Hz
    private static let longest = Int(EchoCanceller.sampleRate / 72)

    private struct Candidate {
        let pitch: Double
        let cost: Double
    }

    init(pitches: [Double?]) {
        self.pitches = pitches
    }

    /// `known` is what a quieter moment before this sound has shown.
    init(_ sound: EchoCanceller.Result, quiet known: Quiet = Quiet()) {
        let voice = Self.highPassed(sound.voice), echo = Self.highPassed(sound.echo)
        let frames = voice.count / Self.hop
        let loudness = Self.power(voice, frames), leak = Self.power(echo, frames)

        let room = min(known.room, Self.low(loudness.filter { $0 > 0 }, 0.05))
        let audible = leak.indices.filter { leak[$0] > 1e-8 }
        let left = min(known.leak, Self.low(audible.map { loudness[$0] / leak[$0] }, 0.08))
        quiet = Quiet(room: room, leak: left)
        let present = (0..<frames).map { t in
            loudness[t] > max(2.5e-6, room * 8) && loudness[t] > left * leak[t] * 10
        }

        let candidates = UnsafeMutableBufferPointer<[Candidate]>.allocate(capacity: frames)
        candidates.initialize(repeating: [])
        defer { candidates.deinitialize().deallocate() }
        nonisolated(unsafe) let results = candidates
        let chunk = 500
        DispatchQueue.concurrentPerform(iterations: (frames + chunk - 1) / chunk) { part in
            var difference = [Float](repeating: 0, count: Self.longest + 1)
            for t in (part * chunk)..<min(frames, (part + 1) * chunk) where present[t] {
                results[t] = Self.candidates(voice, at: t * Self.hop, &difference)
            }
        }
        pitches = Self.path(candidates)
    }

    /// Periods that fit the sound around a moment (the YIN measure), each with how badly it fits.
    private static func candidates(_ sound: [Float], at centre: Int, _ difference: inout [Float]) -> [Candidate] {
        let start = centre - (window + longest) / 2
        guard start >= 0, start + window + longest < sound.count else { return [] }
        sound.withUnsafeBufferPointer { buffer in
            let base = buffer.baseAddress! + start
            for lag in 1...longest { vDSP_distancesq(base, 1, base + lag, 1, &difference[lag], vDSP_Length(window)) }
        }
        var fit = [Double](repeating: 1, count: longest + 1)
        var sum = 0.0
        for lag in 1...longest {
            sum += Double(difference[lag])
            fit[lag] = sum > 0 ? Double(difference[lag]) * Double(lag) / sum : 1
        }
        var found: [Candidate] = []
        for lag in shortest..<longest where fit[lag] < 0.45 && fit[lag] <= fit[lag - 1] && fit[lag] < fit[lag + 1] {
            let a = Double(difference[lag - 1]), b = Double(difference[lag]), c = Double(difference[lag + 1])
            let bend = a - 2 * b + c
            let period = Double(lag) + (bend > 0 ? 0.5 * (a - c) / bend : 0)
            let pitch = 69 + 12 * log2(EchoCanceller.sampleRate / period / 440)
            // Twice the period fits as well as the period itself: prefer the shorter.
            found.append(Candidate(pitch: pitch, cost: fit[lag] + 0.0012 * (100 - pitch)))
        }
        return Array(found.sorted { $0.cost < $1.cost }.prefix(5))
    }

    /// The likeliest line through the candidates. A voice moves; it doesn't leap an octave for a hundredth of a second.
    private static func path(_ candidates: UnsafeMutableBufferPointer<[Candidate]>) -> [Double?] {
        let silence = 0.34, change = 0.08
        var costs = [0.0]                       // silence first, then each candidate
        var pitches: [Double?] = [nil]
        var links: [[Int]] = []
        for options in candidates {
            var nextCosts: [Double] = [], nextPitches: [Double?] = [], from: [Int] = []
            func add(_ pitch: Double?, _ cost: Double) {
                var best = Double.infinity, link = 0
                for (i, before) in pitches.enumerated() {
                    let move: Double = switch (before, pitch) {
                    case (nil, nil): 0
                    case (let a?, let b?): min(0.6, 0.03 * abs(a - b))
                    default: change
                    }
                    if costs[i] + move < best { (best, link) = (costs[i] + move, i) }
                }
                nextCosts.append(best + cost)
                nextPitches.append(pitch)
                from.append(link)
            }
            add(nil, options.isEmpty ? 0 : silence)
            for option in options { add(option.pitch, option.cost) }
            costs = nextCosts
            pitches = nextPitches
            links.append(from)
        }
        var state = costs.indices.min { costs[$0] < costs[$1] } ?? 0
        var line = [Double?](repeating: nil, count: links.count)
        for t in links.indices.reversed() {
            line[t] = state == 0 ? nil : candidates[t][state - 1].pitch
            state = links[t][state]
        }
        return line
    }

    // MARK: - Loudness

    private static func power(_ sound: [Float], _ frames: Int) -> [Float] {
        (0..<frames).map { t in
            let from = max(0, t * hop - window / 2), to = min(sound.count, t * hop + window / 2)
            return vDSP.meanSquare(sound[from..<to])
        }
    }

    private static func low(_ values: [Float], _ share: Double) -> Float {
        values.isEmpty ? 0 : values.sorted()[Int(Double(values.count - 1) * share)]
    }

    /// Below 80 Hz there is only the bass drum and the room.
    private static func highPassed(_ sound: [Float]) -> [Float] {
        let w = 2 * Double.pi * 80 / EchoCanceller.sampleRate, alpha = sin(w) / 2.squareRoot(), a0 = 1 + alpha
        let b = (1 + cos(w)) / 2 / a0
        guard var filter = vDSP.Biquad(coefficients: [b, -2 * b, b, -2 * cos(w) / a0, (1 - alpha) / a0],
                                       channelCount: 1, sectionCount: 1, ofType: Float.self) else { return sound }
        return filter.apply(input: sound)
    }
}
