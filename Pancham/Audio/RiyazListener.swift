import AVFoundation
#if os(macOS)
import CoreAudio
#endif
import Observation

/// Records a riyaz session, both the singer and what the app itself played, and has it graded when it ends.
/// The recording stays in memory and is let go as soon as the breakdown is made.
@MainActor @Observable
final class RiyazListener {
    enum State: Equatable {
        case idle, listening, grading
    }

    private(set) var state = State.idle
    /// Why the singer can't be heard. The session goes on without a grade.
    private(set) var trouble: Breakdown.Trouble?

    /// How the notes landed so far, and the one being sung.
    private(set) var marks = LiveMarks()

    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var stretches: [RecordedStretch] = []
    @ObservationIgnored private let live = LiveRecording()

    /// Matras of music so far, sung to or not.
    var matras: Int { stretches.reduce(0) { $0 + $1.played.matras.count } }

    /// How long that music was, in seconds.
    var seconds: Double { stretches.reduce(0) { $0 + Double($1.played.matras.count) * $1.played.matra } }

    /// Listens from now until `finish`, whenever `playback` plays. `sa` is asked for again as the session goes on.
    func start(with playback: PlaybackEngine, sa: @escaping @MainActor () -> Int) async {
        guard state == .idle else { return }
        state = .listening
        trouble = nil
        stretches = []
        marks = LiveMarks()

        if await AVCaptureDevice.requestAccess(for: .audio) {
            // The person may have finished while macOS was asking.
            guard state == .listening else { return }
            SoundSession.isListening = true
            microphone = Microphone(live)
            if microphone == nil { trouble = .noMicrophone }
        } else {
            trouble = .notAllowed
        }
        guard state == .listening else { return }
        let live = live
        playback.onOutput = { buffer, time in
            guard time.isHostTimeValid else { return }
            live.addPlayed(buffer, at: AVAudioTime.seconds(forHostTime: time.hostTime))
        }
        playback.onStretch = { [weak self] stretch in
            self?.keep()
            guard let stretch else { return }
            #if os(iOS)
            self?.microphone?.wake()
            #endif
            live.begin(stretch)
            self?.marks.begin(at: Int((stretch.matra - 1e-3).rounded(.up)))
        }
        if microphone != nil { watch = Task { [weak self] in await self?.follow(sa) } }
    }

    /// Marks each note as it is sung, a few times a second.
    private func follow(_ sa: @MainActor () -> Int) async {
        var judge = LiveJudge()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
            guard let (recorded, now) = live.latest(LiveJudge.window) else { continue }
            let sa = sa(), before = judge
            let (after, heard) = await Task.detached(priority: .userInitiated) {
                var judge = before
                let looks = judge.listen(to: recorded, until: now, sa: sa)
                return (judge, looks)
            }.value
            judge = after
            // The music may have moved on to another place meanwhile.
            guard let heard, !Task.isCancelled, live.isPlaying(recorded.played.origin) else { continue }
            var next = marks
            next.add(heard)
            if next != marks { marks = next }
        }
    }

    /// Stops listening without a breakdown.
    func cancel(_ playback: PlaybackEngine) {
        close(playback)
        stretches = []
        state = .idle
    }

    /// Stops listening and says how it went.
    func finish(_ playback: PlaybackEngine, sa: Int) async -> Breakdown {
        close(playback)
        state = .grading
        defer { state = .idle }
        let recorded = stretches, trouble = trouble
        stretches = []
        return await Task.detached(priority: .userInitiated) {
            Breakdown(SessionRecording(recorded).judge(sa: sa), trouble: trouble)
        }.value
    }

    private func close(_ playback: PlaybackEngine) {
        watch?.cancel()
        watch = nil
        keep()
        playback.onStretch = nil
        playback.onOutput = nil
        microphone?.stop()
        microphone = nil
        SoundSession.isListening = false
    }

    private func keep() {
        if let done = live.end(at: AVAudioTime.seconds(forHostTime: mach_absolute_time())) { stretches.append(done) }
    }
}

/// The stretch being played now, filled from the audio threads.
private final class LiveRecording: @unchecked Sendable {
    private let lock = NSLock()
    private var stretch: PlaybackEngine.Stretch?
    private var voice = TimedSound(), played = TimedSound()
    private let resampler = Resampler()

    func begin(_ stretch: PlaybackEngine.Stretch) {
        lock.withLock {
            self.stretch = stretch
            (voice, played) = (TimedSound(), TimedSound())
        }
    }

    func end(at now: Double) -> RecordedStretch? {
        lock.withLock {
            defer {
                stretch = nil
                (voice, played) = (TimedSound(), TimedSound())
            }
            guard let stretch else { return nil }
            let matra = 60 / stretch.bpm
            let first = Int((stretch.matra - 1e-3).rounded(.up))
            let last = Int(stretch.matra + (now - stretch.heardAt) / matra)
            guard last > first else { return nil }
            let zero = stretch.heardAt - stretch.matra * matra
            return RecordedStretch(played: PlayedStretch(origin: zero, bpm: stretch.bpm, matras: first..<last),
                                   voice: voice, sound: played)
        }
    }

    /// The last seconds of the stretch being played, and the moment they end.
    func latest(_ seconds: Double) -> (RecordedStretch, Double)? {
        lock.withLock {
            guard let stretch, let end = voice.end, let soundEnd = played.end else { return nil }
            let now = min(end, soundEnd), matra = 60 / stretch.bpm
            let first = Int((stretch.matra - 1e-3).rounded(.up))
            let last = Int(stretch.matra + (now - stretch.heardAt) / matra)
            guard last > first else { return nil }
            let from = now - seconds - 0.5
            return (RecordedStretch(played: PlayedStretch(origin: stretch.heardAt - stretch.matra * matra, bpm: stretch.bpm, matras: first..<last),
                                    voice: voice.tail(from: from), sound: played.tail(from: from)), now)
        }
    }

    func isPlaying(_ origin: Double) -> Bool {
        lock.withLock { stretch.map { $0.heardAt - $0.matra * 60 / $0.bpm == origin } ?? false }
    }

    #if DEBUG
    var playing: PlaybackEngine.Stretch? { lock.withLock { stretch } }
    #endif

    func addVoice(_ samples: UnsafeBufferPointer<Float>, at time: Double) {
        lock.withLock {
            if stretch != nil { voice.add(samples, at: time) }
        }
    }

    func addPlayed(_ buffer: AVAudioPCMBuffer, at time: Double) {
        lock.withLock {
            guard stretch != nil else { return }
            resampler.convert(buffer) { played.add($0, at: time) }
        }
    }
}

/// Brings sound to the rate and the one channel that the grading works in.
final class Resampler {
    private static let format = AVAudioFormat(standardFormatWithSampleRate: EchoCanceller.sampleRate, channels: 1)!
    private var converter: AVAudioConverter?

    func convert(_ buffer: AVAudioPCMBuffer, _ use: (UnsafeBufferPointer<Float>) -> Void) {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.format)
        }
        let ratio = EchoCanceller.sampleRate / buffer.format.sampleRate
        guard let converter,
              let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64)
        else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        if let samples = out.floatChannelData?[0] {
            use(UnsafeBufferPointer(start: samples, count: Int(out.frameLength)))
        }
    }
}

#if os(iOS)
/// The phone's microphone, heard at the rate that the grading works in.
private final class Microphone {
    private let source: VoiceSource

    init?(_ live: LiveRecording) {
        #if DEBUG
        if let singer = TestSinger(playing: { live.playing }, hear: { live.addVoice($0, at: $1) }) {
            source = singer
            return
        }
        #endif
        let resampler = Resampler()
        guard let microphone = PhoneMicrophone(bufferSize: 4096, { buffer, time in
            guard time.isHostTimeValid else { return }
            resampler.convert(buffer) { live.addVoice($0, at: AVAudioTime.seconds(forHostTime: time.hostTime)) }
        }) else { return nil }
        source = microphone
    }

    func wake() { source.wake() }
    func stop() { source.stop() }
}
#else
/// The microphone on its own, apart from the engine that plays, so that opening it can't disturb the music.
private final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.harshagrawal.pancham.riyaz.microphone", qos: .userInitiated)
    private let live: LiveRecording

    /// Nil when the Mac has no microphone to give.
    init?(_ live: LiveRecording) {
        self.live = live
        super.init()
        guard let device = Self.device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return nil }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: EchoCanceller.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return nil }
        session.addOutput(output)
        queue.async { [session] in session.startRunning() }
    }

    func stop() {
        queue.async { [session] in session.stopRunning() }
    }

    /// The one chosen in System Settings. A Bluetooth headset's own microphone would turn its music into a phone
    /// call, so the Mac's is used beside one.
    private static var device: AVCaptureDevice? {
        let chosen = AVCaptureDevice.default(for: .audio)
        guard let chosen, [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(UInt32(bitPattern: chosen.transportType)) else {
            return chosen
        }
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        return all.first { UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeBuiltIn } ?? chosen
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        var time = sampleBuffer.presentationTimeStamp
        if let clock = session.synchronizationClock { time = CMSyncConvertTime(time, from: clock, to: CMClockGetHostTimeClock()) }
        try? sampleBuffer.withAudioBufferList { list, _ in
            guard let data = list.first?.mData else { return }
            live.addVoice(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: sampleBuffer.numSamples), at: time.seconds)
        }
    }
}
#endif
