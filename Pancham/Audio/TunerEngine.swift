import Accelerate
import AVFoundation
import Foundation
import Observation

/// One swara rung on the 2-octave riyaz ladder (semitones -12...+12 relative to Sa).
struct Swara: Identifiable, Hashable, Sendable {
    let semitone: Int
    var id: Int { semitone }

    private static let romans = ["Sa", "re", "Re", "ga", "Ga", "Ma", "Ma'", "Pa", "dha", "Dha", "ni", "Ni"]
    private static let glyphs = ["सा", "रे", "रे", "ग", "ग", "म", "म", "प", "ध", "ध", "नि", "नि"]
    private static let komalFlags = [false, true, false, true, false, false, false, false, true, false, true, false]

    var pitchClass: Int { ((semitone % 12) + 12) % 12 }
    var octave: Int { semitone < 0 ? -1 : (semitone >= 12 ? 1 : 0) }
    var roman: String { Self.romans[pitchClass] }
    var glyph: String { Self.glyphs[pitchClass] }
    var isKomal: Bool { Self.komalFlags[pitchClass] }
    var isTivra: Bool { pitchClass == 6 }
    var isMandra: Bool { semitone < 0 }
    var isTaar: Bool { semitone >= 12 }

    /// Precomputed 25-rung ladder from Taar Sa (+12) down to Mandra Sa (-12).
    static let allRungs: [Swara] = (-12...12).reversed().map(Swara.init(semitone:))
}

struct SwaraStat: Identifiable, Sendable {
    var id: Int { swara.semitone }
    let swara: Swara
    let sungSeconds: Double
    let inTuneSeconds: Double
    let bestHold: Double
    var accuracy: Double { sungSeconds > 0 ? inTuneSeconds / sungSeconds : 0 }
}

struct RiyazSummary: Sendable {
    let totalSeconds: Double
    let voicedSeconds: Double
    let inTuneSeconds: Double
    let stats: [SwaraStat]

    var score: Int {
        guard voicedSeconds > 0 else { return 0 }
        return Int((inTuneSeconds / voicedSeconds * 100).rounded())
    }

    var feedback: String {
        if voicedSeconds < 2 { return "Sing a few sustained notes to get a riyaz reading." }
        switch score {
        case 85...100: return "Steady, centred intonation across the session."
        case 65..<85:  return "Solid grounding — spend a few slow holds on the softer swaras."
        case 45..<65:  return "Finding the centre — slow down and lock each note against the tanpura."
        default:       return "Warm-up session — hold Sa and Pa first to anchor the ear."
        }
    }

    var needsWork: [SwaraStat] {
        stats.filter { $0.sungSeconds >= 1.0 && $0.accuracy < 0.50 }
            .sorted { $0.accuracy < $1.accuracy }
    }
}

/// Isolated 20 Hz live pitch telemetry so static controls and ladder rungs never re-render while singing.
@MainActor @Observable
final class TunerTelemetry {
    var pitchHz: Double? = nil
    var midiFloat: Double? = nil
    var nearestSemitone: Int? = nil
    var cents: Double = 0
    var onTarget: Bool = false
    var holdSeconds: Double = 0

    func reset() {
        pitchHz = nil
        midiFloat = nil
        nearestSemitone = nil
        cents = 0
        onTarget = false
        holdSeconds = 0
    }
}

/// Real-time continuous tanpura drone + Accelerate/vDSP YIN vocal pitch tuner.
@MainActor @Observable
final class TunerEngine {
    enum MicPermission: Equatable, Sendable {
        case unknown
        case granted
        case denied
    }

    static let saRange: ClosedRange<Int> = 45...72
    static let inTuneThresholdCents: Double = 12
    static let noDroneMessage = "Your \(Device.name) isn't playing any sound just now. Check the sound output, then turn the drone off and on."
    static let targetHoldGoal: Double = 4.0

    // MARK: - Observable State (Low-Frequency)

    let live = TunerTelemetry()

    var tonicMidi: Int = 57 {
        didSet {
            drone.tuning = TanpuraTuning(tonicMidi: tonicMidi, firstString: topString)
        }
    }

    var topString: TanpuraTuning.FirstString = .pa {
        didSet {
            drone.tuning = TanpuraTuning(tonicMidi: tonicMidi, firstString: topString)
        }
    }

    var droneOn: Bool = true {
        didSet {
            if droneOn != oldValue {
                if droneOn { startDrone() } else { stopDrone() }
            }
        }
    }

    var droneVolume: Float = 0.70 {
        didSet {
            if droneOn && !isFadingOut {
                droneMix.outputVolume = droneVolume
            }
        }
    }

    var targetSemitone: Int? = nil {
        didSet {
            if targetSemitone != oldValue {
                live.holdSeconds = 0
                live.onTarget = false
            }
        }
    }

    private(set) var micPermission: MicPermission = .unknown
    private(set) var isListening: Bool = false
    private(set) var sessionActive: Bool = false
    private(set) var lastSummary: RiyazSummary? = nil
    private(set) var audioError: String? = nil

    // MARK: - Audio Graph & Off-Main-Thread DSP

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let droneMix = AVAudioMixerNode()
    @ObservationIgnored private let drone = TanpuraDrone(tuning: TanpuraTuning(tonicMidi: 57, firstString: .pa))
    @ObservationIgnored private var graphBuilt = false
    #if os(iOS)
    @ObservationIgnored private var microphone: PhoneMicrophone?
    #else
    @ObservationIgnored private var tapInstalled = false
    #endif
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var withVoice = false
    @ObservationIgnored private var isFadingOut = false

    @ObservationIgnored private var beginTask: Task<Void, Never>?
    @ObservationIgnored private var droneFadeTask: Task<Void, Never>?
    @ObservationIgnored private var configObserver: NSObjectProtocol?

    @ObservationIgnored private let dspQueue = DispatchQueue(
        label: "com.harshagrawal.pancham.tuner.dsp",
        qos: .userInitiated
    )
    @ObservationIgnored private let yinDetector = YINDetector()
    @ObservationIgnored private var smoothedMidi: Double?
    @ObservationIgnored private var lastVoicedTime: Date?
    @ObservationIgnored private var sessionStartTime: Date?
    @ObservationIgnored private var sessionFrames: [(semitone: Int, inTune: Bool, dt: Double)] = []
    @ObservationIgnored private var currentRunSemitone: Int?
    @ObservationIgnored private var currentRunHold: Double = 0
    @ObservationIgnored private var bestHoldBySemitone: [Int: Double] = [:]

    static func noteName(_ midi: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[((midi % 12) + 12) % 12])\((midi / 12) - 1)"
    }

    static func harmoniumKey(_ midi: Int) -> String {
        let keys = [
            "Safed 1", "Kali 1", "Safed 2", "Kali 2", "Safed 3", "Safed 4",
            "Kali 3", "Safed 5", "Kali 4", "Safed 6", "Kali 5", "Safed 7",
        ]
        return keys[((midi % 12) + 12) % 12]
    }

    init() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleRouteChange()
            }
        }
    }

    deinit {
        if let obs = configObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        beginTask?.cancel()
        droneFadeTask?.cancel()
        engine.stop()
    }

    // MARK: - Lifecycle

    /// Without the voice, the microphone is neither asked for nor opened.
    func begin(withVoice: Bool) {
        self.withVoice = withVoice
        beginTask?.cancel()
        isActive = true
        audioError = nil

        beginTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.drone.preload()
            guard !Task.isCancelled, self.isActive else { return }

            var granted = false
            if withVoice {
                granted = await self.ensureMicPermission()
                guard !Task.isCancelled, self.isActive else { return }
                self.micPermission = granted ? .granted : .denied
            }

            SoundSession.isListening = granted
            self.setupGraph()
            if granted {
                self.installMicTap()
            }
            if self.ensureEngineRunning() {
                self.isListening = granted
                if self.droneOn {
                    self.startDrone()
                }
            }
        }
    }

    func end() {
        isActive = false
        beginTask?.cancel()
        beginTask = nil
        droneFadeTask?.cancel()
        droneFadeTask = nil

        removeMicTap()
        drone.stop()
        droneMix.outputVolume = 0
        if engine.isRunning {
            engine.stop()
        }
        SoundSession.isListening = false

        isListening = false
        isFadingOut = false
        sessionActive = false
        sessionFrames.removeAll()
        bestHoldBySemitone.removeAll()
        smoothedMidi = nil
        lastVoicedTime = nil
        live.reset()
    }

    private func handleRouteChange() {
        guard isActive else { return }
        removeMicTap()
        drone.stop()
        if engine.isRunning {
            engine.stop()
        }
        let hears = withVoice && micPermission == .granted
        if hears {
            installMicTap()
        }
        if ensureEngineRunning() {
            isListening = hears
            if droneOn {
                startDrone()
            }
        }
    }

    // MARK: - Audio Graph

    private func setupGraph() {
        guard !graphBuilt else { return }
        engine.attach(droneMix)
        engine.connect(droneMix, to: engine.mainMixerNode, format: nil)
        droneMix.outputVolume = 0

        drone.connect(in: engine, to: droneMix)
        graphBuilt = true
    }

    @discardableResult
    private func ensureEngineRunning() -> Bool {
        setupGraph()
        guard !engine.isRunning else { return true }
        do {
            try SoundSession.activate()
            try engine.start()
            audioError = nil
            return true
        } catch {
            audioError = "Audio engine failed to start: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Tanpura Drone

    private func startDrone() {
        guard isActive else { return }
        guard ensureEngineRunning() else { return }

        #if os(iOS)
        microphone?.wake()
        #endif
        droneFadeTask?.cancel()
        isFadingOut = false

        guard drone.start() else {
            audioError = Self.noDroneMessage
            return
        }
        audioError = nil

        // Smooth 0.8s fade-in that tracks live `droneVolume` changes.
        droneFadeTask = Task { @MainActor [weak self] in
            let steps = 20
            for step in 1...steps {
                guard let self, !Task.isCancelled, self.isActive, self.droneOn else { return }
                let frac = Float(step) / Float(steps)
                self.droneMix.outputVolume = self.droneVolume * frac
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    private func stopDrone() {
        if audioError == Self.noDroneMessage { audioError = nil }
        droneFadeTask?.cancel()
        isFadingOut = true
        let startVol = droneMix.outputVolume
        droneFadeTask = Task { @MainActor [weak self] in
            let steps = 6
            for step in 1...steps {
                guard let self, !Task.isCancelled else { return }
                let frac = 1.0 - (Float(step) / Float(steps))
                self.droneMix.outputVolume = startVol * frac
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard let self, !Task.isCancelled else { return }
            self.droneMix.outputVolume = 0
            self.drone.stop()
            self.isFadingOut = false
        }
    }

    // MARK: - Microphone Capture & Real-Time-Safe DSP Pipeline

    private func ensureMicPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    cont.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    private func installMicTap() {
        removeMicTap()
        let detector = yinDetector
        let queue = dspQueue
        let hear: AVAudioNodeTapBlock = { [weak self] buffer, _ in
            // Real-time audio thread: ONLY copy samples and hand off to DSP queue (no YIN math, no Task).
            guard let ch = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength), sampleRate = buffer.format.sampleRate
            guard count >= 512 else { return }
            let copy = Array(UnsafeBufferPointer(start: ch, count: min(count, 4096)))
            queue.async { [weak self] in
                let hz = detector.detectPitch(samples: copy, sampleRate: sampleRate)
                DispatchQueue.main.async { [weak self] in
                    self?.applyPitch(hz)
                }
            }
        }
        #if os(iOS)
        microphone = PhoneMicrophone(bufferSize: 2048, hear)
        #else
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 2048, format: format, block: hear)
        tapInstalled = true
        #endif
    }

    private func removeMicTap() {
        #if os(iOS)
        microphone?.stop()
        microphone = nil
        #else
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        #endif
    }

    // MARK: - Pitch Telemetry & Riyaz Session

    private func applyPitch(_ hz: Double?) {
        guard isActive else { return }
        let now = Date()

        guard let hz, hz >= 70, hz <= 1100 else {
            // Reset lastVoicedTime on silence so resuming after a pause never awards phantom hold time.
            lastVoicedTime = nil
            smoothedMidi = nil
            currentRunSemitone = nil
            currentRunHold = 0
            live.pitchHz = nil
            live.midiFloat = nil
            live.nearestSemitone = nil
            live.cents = 0
            live.onTarget = false
            live.holdSeconds = 0
            return
        }

        let dt = lastVoicedTime.map { min(0.25, max(0, now.timeIntervalSince($0))) } ?? 0.045
        lastVoicedTime = now

        let rawMidi = 69.0 + 12.0 * log2(hz / 440.0)
        let smoothed: Double
        if let prev = smoothedMidi, abs(rawMidi - prev) < 1.5 {
            smoothed = prev * 0.65 + rawMidi * 0.35
        } else {
            smoothed = rawMidi
        }
        smoothedMidi = smoothed

        let relFloat = smoothed - Double(tonicMidi)
        let nearest = Int(relFloat.rounded())
        let cents = (relFloat - Double(nearest)) * 100.0
        let inTune = abs(cents) <= Self.inTuneThresholdCents

        live.pitchHz = hz
        live.midiFloat = relFloat
        live.nearestSemitone = nearest
        live.cents = cents

        if let target = targetSemitone {
            if nearest == target && inTune {
                live.onTarget = true
                live.holdSeconds += dt
            } else {
                live.onTarget = false
                live.holdSeconds = 0
            }
        } else {
            live.onTarget = inTune
            live.holdSeconds = 0
        }

        if sessionActive, (-12...12).contains(nearest) {
            sessionFrames.append((semitone: nearest, inTune: inTune, dt: dt))
            if inTune && currentRunSemitone == nearest {
                currentRunHold += dt
                bestHoldBySemitone[nearest] = max(bestHoldBySemitone[nearest] ?? 0, currentRunHold)
            } else if inTune {
                currentRunSemitone = nearest
                currentRunHold = dt
                bestHoldBySemitone[nearest] = max(bestHoldBySemitone[nearest] ?? 0, dt)
            } else {
                currentRunSemitone = nil
                currentRunHold = 0
            }
        } else {
            // A note off the ladder isn't counted, but it still ends the hold before it.
            currentRunSemitone = nil
            currentRunHold = 0
        }
    }

    func startSession() {
        lastSummary = nil
        sessionFrames.removeAll()
        bestHoldBySemitone.removeAll()
        currentRunSemitone = nil
        currentRunHold = 0
        sessionStartTime = Date()
        sessionActive = true
    }

    func endSession() {
        guard sessionActive else { return }
        sessionActive = false
        let total = sessionStartTime.map { max(0, Date().timeIntervalSince($0)) } ?? 0

        var sungByNote: [Int: Double] = [:]
        var inTuneByNote: [Int: Double] = [:]
        var voiced: Double = 0
        var inTuneTotal: Double = 0

        for f in sessionFrames {
            voiced += f.dt
            sungByNote[f.semitone, default: 0] += f.dt
            if f.inTune {
                inTuneTotal += f.dt
                inTuneByNote[f.semitone, default: 0] += f.dt
            }
        }

        let stats = sungByNote.keys.sorted().map { semi in
            SwaraStat(
                swara: Swara(semitone: semi),
                sungSeconds: sungByNote[semi] ?? 0,
                inTuneSeconds: inTuneByNote[semi] ?? 0,
                bestHold: bestHoldBySemitone[semi] ?? 0
            )
        }.sorted { $0.sungSeconds > $1.sungSeconds }

        lastSummary = RiyazSummary(
            totalSeconds: total,
            voicedSeconds: voiced,
            inTuneSeconds: inTuneTotal,
            stats: stats
        )
        sessionFrames.removeAll()
        bestHoldBySemitone.removeAll()
    }
}

// MARK: - Accelerate / vDSP YIN Pitch Detector (Fixed-Window, Reusable Scratch Buffers)

private final class YINDetector: @unchecked Sendable {
    private var diffBuf: [Float] = []
    private var cmndBuf: [Float] = []
    private var scratch: [Float] = []

    /// Detects fundamental frequency (70–1100 Hz) using fixed-window YIN with vDSP vectorization.
    func detectPitch(samples: [Float], sampleRate: Double) -> Double? {
        let n = samples.count
        guard n >= 512 else { return nil }

        // RMS loudness gate using vDSP.
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(n))
        guard rms >= 0.008 else { return nil }

        let half = n / 2
        let minTau = max(2, Int(sampleRate / 1100.0))
        let maxTau = min(half - 1, Int(sampleRate / 70.0))
        guard minTau < maxTau else { return nil }

        if diffBuf.count < maxTau + 1 {
            diffBuf = [Float](repeating: 0, count: maxTau + 1)
            cmndBuf = [Float](repeating: 0, count: maxTau + 1)
        }
        if scratch.count < half {
            scratch = [Float](repeating: 0, count: half)
        }

        // Fixed window `W = half` eliminates subharmonic octave-down window bias.
        diffBuf[0] = 0
        samples.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            let wLen = vDSP_Length(half)
            for tau in 1...maxTau {
                vDSP_vsub(base.advanced(by: tau), 1, base, 1, &scratch, 1, wLen)
                var sqSum: Float = 0
                vDSP_svesq(scratch, 1, &sqSum, wLen)
                diffBuf[tau] = sqSum
            }
        }

        // Cumulative mean normalized difference (CMND).
        cmndBuf[0] = 1
        var runningSum: Float = 0
        for tau in 1...maxTau {
            runningSum += diffBuf[tau]
            cmndBuf[tau] = runningSum > 0 ? diffBuf[tau] * Float(tau) / runningSum : 1
        }

        // Find first dip below threshold (0.15).
        let threshold: Float = 0.15
        var tauFound: Int? = nil
        var tau = minTau
        while tau <= maxTau {
            if cmndBuf[tau] < threshold {
                while tau + 1 <= maxTau && cmndBuf[tau + 1] < cmndBuf[tau] {
                    tau += 1
                }
                tauFound = tau
                break
            }
            tau += 1
        }
        guard let bestTau = tauFound else { return nil }

        // Parabolic interpolation around `bestTau`.
        let refinedTau: Double
        if bestTau > 1 && bestTau < maxTau {
            let s0 = Double(cmndBuf[bestTau - 1])
            let s1 = Double(cmndBuf[bestTau])
            let s2 = Double(cmndBuf[bestTau + 1])
            let denom = s0 - 2 * s1 + s2
            if abs(denom) > 1e-9 {
                refinedTau = Double(bestTau) + 0.5 * (s0 - s2) / denom
            } else {
                refinedTau = Double(bestTau)
            }
        } else {
            refinedTau = Double(bestTau)
        }

        guard refinedTau > 0 else { return nil }
        return sampleRate / refinedTau
    }
}
