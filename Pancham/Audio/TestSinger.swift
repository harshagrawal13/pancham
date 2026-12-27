#if os(iOS) && DEBUG
import AVFoundation

/// Sings the alankars in place of the microphone, for the tests: a simulator has nobody in front of it. Every ninth note
/// is a little low. Only a debug build has it, and only when `PANCHAM_TEST_SINGER` is set.
final class TestSinger: VoiceSource {
    private let timer: DispatchSourceTimer
    private static let rate = EchoCanceller.sampleRate

    /// `playing` is what is being played now, and `hear` is given the voice and when it began.
    init?(playing: @escaping () -> PlaybackEngine.Stretch?, hear: @escaping (UnsafeBufferPointer<Float>, Double) -> Void) {
        guard ProcessInfo.processInfo.environment["PANCHAM_TEST_SINGER"] != nil else { return nil }
        let sa = UserDefaults.standard.object(forKey: "riyazSa") as? Int ?? 61
        var pitches: [Double?] = [], held: Double?
        for (index, note) in AlankarSession.composition().sections[0].lines.flatMap(\.cellTexts).enumerated() {
            switch SwaraPitch.classify(Substring(note), tonic: sa) {
            case .note(let midi): held = Double(midi) - (index % 9 == 4 ? 0.6 : 0)
            case .sustain: break
            case .rest: held = nil
            }
            pitches.append(held)
        }

        var origin: Double?, sung = 0.0, phase = 0.0
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.harshagrawal.pancham.test-singer"))
        timer.schedule(deadline: .now(), repeating: .milliseconds(50))
        timer.setEventHandler {
            let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
            guard let stretch = playing() else { return origin = nil }
            if origin != stretch.heardAt { (origin, sung) = (stretch.heardAt, max(now - 0.05, stretch.heardAt)) }
            let count = Int((now - sung) * Self.rate)
            guard count > 0 else { return }
            let samples = (0..<count).map { i -> Float in
                let matra = stretch.matra + (sung + Double(i) / Self.rate - stretch.heardAt) * stretch.bpm / 60
                let index = Int(matra), into = matra - Double(index)
                guard matra >= 0, pitches.indices.contains(index), let midi = pitches[index] else { return 0 }
                phase += 440 * pow(2, (midi - 69) / 12) / Self.rate
                let wave = (1...5).reduce(0) { $0 + sin(2 * Double.pi * phase * Double($1)) / Double($1) }
                return Float(0.12 * wave * min(1, into * 12, (1 - into) * 12))
            }
            samples.withUnsafeBufferPointer { hear($0, sung) }
            sung += Double(count) / Self.rate
        }
        timer.resume()
    }

    func wake() {}
    func stop() { timer.cancel() }
}
#endif
