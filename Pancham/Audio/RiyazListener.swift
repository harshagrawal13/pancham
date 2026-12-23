import AVFoundation
import CoreAudio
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

    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var stretches: [RecordedStretch] = []
    @ObservationIgnored private let live = LiveRecording()

    /// Matras of music so far, sung to or not.
    var matras: Int { stretches.reduce(0) { $0 + $1.played.matras.count } }

    /// Listens from now until `finish`, whenever `playback` plays.
    func start(with playback: PlaybackEngine) async {
        guard state == .idle else { return }
        state = .listening
        trouble = nil
        stretches = []

        if await AVCaptureDevice.requestAccess(for: .audio) {
            // The person may have finished while macOS was asking.
            guard state == .listening else { return }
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
            if let stretch { live.begin(stretch) }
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
        keep()
        playback.onStretch = nil
        playback.onOutput = nil
        microphone?.stop()
        microphone = nil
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
    private var converter: AVAudioConverter?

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

    func addVoice(_ samples: UnsafeBufferPointer<Float>, at time: Double) {
        lock.withLock {
            if stretch != nil { voice.add(samples, at: time) }
        }
    }

    func addPlayed(_ buffer: AVAudioPCMBuffer, at time: Double) {
        lock.withLock {
            guard stretch != nil else { return }
            if converter?.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: Microphone.format)
            }
            let ratio = EchoCanceller.sampleRate / buffer.format.sampleRate
            guard let converter,
                  let out = AVAudioPCMBuffer(pcmFormat: Microphone.format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64)
            else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : buffer
            }
            if let samples = out.floatChannelData?[0] {
                played.add(UnsafeBufferPointer(start: samples, count: Int(out.frameLength)), at: time)
            }
        }
    }
}

/// The microphone on its own, apart from the engine that plays, so that opening it can't disturb the music.
private final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let format = AVAudioFormat(standardFormatWithSampleRate: EchoCanceller.sampleRate, channels: 1)!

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
