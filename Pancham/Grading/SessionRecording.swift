import Foundation

/// Sound at 16 kHz that remembers when each part of it happened. Two devices never run at quite the same speed, and
/// over minutes that would pull the singer and the sitar apart.
struct TimedSound: Sendable {
    private(set) var samples: [Float] = []
    /// Where each buffer began, in samples, and when, in seconds on the host's clock.
    private var marks: [(sample: Int, time: Double)] = []
    /// When the last buffer ended. Nil before there is one.
    private(set) var end: Double?

    mutating func add(_ buffer: UnsafeBufferPointer<Float>, at time: Double) {
        guard !buffer.isEmpty else { return }
        // Sound that went missing leaves a silence, or everything after it would come too early.
        let gap = end.map { time - $0 } ?? 0
        if gap > 0.03, gap < 60 { samples.append(contentsOf: repeatElement(0, count: Int(gap * EchoCanceller.sampleRate))) }
        marks.append((samples.count, time))
        samples.append(contentsOf: buffer)
        end = time + Double(buffer.count) / EchoCanceller.sampleRate
    }

    /// Only what was heard from `time` on, a buffer or so more.
    func tail(from time: Double) -> TimedSound {
        guard let first = marks.lastIndex(where: { $0.time <= time }) else { return self }
        var out = TimedSound()
        out.samples = Array(samples[marks[first].sample...])
        out.marks = marks[first...].map { ($0.sample - marks[first].sample, $0.time) }
        out.end = end
        return out
    }

    /// The sound from `start` on, at exactly 16 kHz by the host's clock.
    func aligned(from start: Double, count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        guard let first = marks.first, samples.count > 4 else { return out }
        // The line through the marks: the device's true speed, without the jitter of single buffers.
        let n = Double(marks.count)
        let meanS = marks.reduce(0) { $0 + Double($1.sample - first.sample) } / n
        let meanT = marks.reduce(0) { $0 + ($1.time - first.time) } / n
        var st = 0.0, tt = 0.0
        for mark in marks {
            let t = mark.time - first.time - meanT
            st += (Double(mark.sample - first.sample) - meanS) * t
            tt += t * t
        }
        let nominal = EchoCanceller.sampleRate
        // Too short a stretch says nothing about speed.
        let speed = tt > 0 && marks.last!.time - first.time > 5 ? min(nominal * 1.002, max(nominal * 0.998, st / tt)) : nominal
        let zero = Double(first.sample) + meanS + (start - first.time - meanT) * speed

        for i in 0..<count {
            let at = zero + Double(i) * speed / nominal
            guard at >= 1, at < Double(samples.count - 2) else { continue }
            let k = Int(at), x = Float(at - Double(k))
            let a = samples[k - 1], b = samples[k], c = samples[k + 1], d = samples[k + 2]
            out[i] = b + 0.5 * x * (c - a + x * (2 * a - 5 * b + 4 * c - d + x * (3 * (b - c) + d - a)))
        }
        return out
    }
}

/// One stretch of a session as it was recorded. Its `played.origin` is on the host's clock.
struct RecordedStretch: Sendable {
    let played: PlayedStretch
    let voice: TimedSound
    /// What the app sent to the speaker.
    let sound: TimedSound
}

/// Everything recorded in a session, ready to be judged.
struct SessionRecording {
    let stretches: [RecordedStretch]

    init(_ stretches: [RecordedStretch]) {
        self.stretches = stretches
    }

    func judge(sa: Int) -> [JudgedNote] {
        // All in one row, so that the way the app's sound reaches the microphone is learnt from the whole session.
        var voice: [Float] = [], sound: [Float] = []
        var placed: [PlayedStretch] = []
        for stretch in stretches {
            let played = stretch.played
            let start = played.origin + Double(played.matras.lowerBound) * played.matra - 0.5
            // Long enough for a singer who comes in late.
            let count = Int((Double(played.matras.count) * played.matra + 1.5) * EchoCanceller.sampleRate)
            let offset = Double(voice.count) / EchoCanceller.sampleRate
            placed.append(PlayedStretch(origin: played.origin - start + offset, bpm: played.bpm, matras: played.matras))
            voice += stretch.voice.aligned(from: start, count: count)
            sound += stretch.sound.aligned(from: start, count: count)
        }
        guard !voice.isEmpty else { return [] }
        let track = PitchTrack(EchoCanceller.cancel(recording: voice, played: sound))
        return placed.flatMap { NoteJudge.judge(track, sa: sa, stretch: $0) }
    }
}
