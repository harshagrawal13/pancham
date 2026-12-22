import AVFoundation
import Foundation
import Observation

/// Parses a single swara token into a MIDI note number relative to `tonic` (Sa).
enum SwaraPitch {
    private static let semitones: [Character: Int] = [
        "S": 0, "s": 0,
        "r": 1, "R": 2,
        "g": 3, "G": 4,
        "M": 5, "m": 5,
        "P": 7, "p": 7,
        "d": 8, "D": 9,
        "n": 10, "N": 11,
    ]

    enum Kind: Sendable {
        case note(UInt8)
        case sustain
        case rest
    }

    static func classify(_ raw: Substring, tonic: Int) -> Kind {
        guard !raw.isEmpty else { return .rest }
        if raw == "-" || raw == "s" { return .sustain }

        var slice = raw
        var octaveShift = 0
        var tivra = false

        while let first = slice.first, first == "." || first == "^" {
            if first == "." { octaveShift -= 12 }
            else if first == "^" { octaveShift += 12 }
            slice = slice.dropFirst()
        }
        while let last = slice.last, last == "'" || last == "." || last == "^" {
            if last == "'" { tivra = true }
            else if last == "." { octaveShift -= 12 }
            else if last == "^" { octaveShift += 12 }
            slice = slice.dropLast()
        }

        guard let base = slice.first, let offset = semitones[base] else {
            return .rest
        }
        let lower = slice.lowercased()
        let validSpelling = slice.count == 1 || [
            "sa", "re", "ri", "ga", "ma", "pa", "dha", "dh", "da", "ni", "ne",
        ].contains(lower)
        guard validSpelling else { return .rest }

        let sharpAdjust = (tivra && (base == "M" || base == "m")) ? 1 : 0
        let midi = tonic + offset + sharpAdjust + octaveShift
        return .note(UInt8(clamping: midi))
    }
}

/// Real-time melodic + metronome playback engine using Apple's native CoreAudio
/// `AVAudioUnitSampler` (bundled `harmonium.sf2` default) and `AVAudioPlayerNode` metronome.
@MainActor @Observable
final class PlaybackEngine {
    enum Instrument: String, CaseIterable, Identifiable, Sendable {
        case sitar
        case vscoStrings
        case harmonium
        case vscoOrgan

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .sitar:       return "Sitar"
            case .vscoStrings: return "Strings"
            case .harmonium:   return "Harmonium"
            case .vscoOrgan:   return "Reed Organ"
            }
        }

        var sf2Name: String {
            switch self {
            case .sitar:       return "sitar"
            case .vscoStrings: return "vsco-strings"
            case .harmonium:   return "harmonium"
            case .vscoOrgan:   return "vsco-organ"
            }
        }

        var gainDB: Float {
            switch self {
            case .sitar:       return 6
            case .vscoStrings: return 6
            case .harmonium:   return 8
            case .vscoOrgan:   return 3
            }
        }
    }

    struct Cursor: Equatable, Sendable {
        let section: Int
        let line: Int
        let cell: Int
    }

    /// What keeps the beat under the melody.
    enum Beat: String, CaseIterable, Identifiable, Sendable {
        case tabla = "Tabla"
        case click = "Click"
        case off = "Off"

        var id: String { rawValue }
    }

    static let noAudioMessage = "Your Mac isn't playing any sound just now. Check the sound output, then try again."
    static let defaultBPM: Double = 120
    nonisolated static let minBPM: Double = 20
    nonisolated static let maxBPM: Double = 300
    static let tonicRange: ClosedRange<Int> = 55...67
    /// The Sa of the dayan recorded in `tabla.sf2` (C#4).
    static let recordedDayanSa = 61

    // MARK: - Observable Transport State

    private(set) var isPlaying: Bool = false
    private(set) var isPaused: Bool = false
    private(set) var countdown: Int? = nil
    private(set) var current: Cursor? = nil
    private(set) var currentStep: Int? = nil
    private(set) var audioError: String? = nil

    // MARK: - Reactive Settings

    var instrument: Instrument = .sitar {
        didSet {
            if instrument != oldValue {
                silenceAllNotes()
                samplerLoaded = loadSamplerVoice(instrument)
            }
        }
    }

    var tonicMidi: Int = 61 {
        didSet {
            if tonicMidi != oldValue {
                drone.tuning = TanpuraTuning(tonicMidi: tonicMidi, firstString: .pa)
                tuneTabla()
                recompileInPlace()
            }
        }
    }

    var tempoOverride: Double? = nil {
        didSet {
            if tempoOverride != oldValue {
                applyTempoChange(oldBPM: oldValue ?? scoreBPM)
            }
        }
    }

    var beat: Beat = .tabla {
        didSet {
            if beat != oldValue {
                recompileInPlace()
            }
        }
    }

    var instrumentVolume: Float = 0.85 {
        didSet { applyVolumes() }
    }

    var metronomeVolume: Float = 0.70 {
        didSet { applyVolumes() }
    }

    var tablaVolume: Float = 0.60 {
        didSet { applyVolumes() }
    }

    var droneEnabled: Bool = true {
        didSet {
            if droneEnabled != oldValue {
                if droneEnabled && isPlaying {
                    if !startDroneIfNeeded() { audioStopped() }
                } else if !droneEnabled {
                    drone.stop()
                }
            }
        }
    }

    var droneVolume: Float = 0.32 {
        didSet { applyVolumes() }
    }

    // MARK: - Native CoreAudio Graph & Background Scheduler

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let melodySampler = AVAudioUnitSampler()
    @ObservationIgnored private let melodyEQ = AVAudioUnitEQ(numberOfBands: 3)
    @ObservationIgnored private let melodyReverb = AVAudioUnitReverb()
    /// Two samplers with one SoundFont, so the dayan can be tuned to Sa without moving the bass drum.
    @ObservationIgnored private let dayanSampler = AVAudioUnitSampler()
    @ObservationIgnored private let bayanSampler = AVAudioUnitSampler()
    @ObservationIgnored private let tablaReverb = AVAudioUnitReverb()
    @ObservationIgnored private let tablaMix = AVAudioMixerNode()
    @ObservationIgnored private let metronomePlayer = AVAudioPlayerNode()
    @ObservationIgnored private let metronomeBuffers = MetronomeBuffers()
    @ObservationIgnored private let melodyMix = AVAudioMixerNode()
    @ObservationIgnored private let metronomeMix = AVAudioMixerNode()
    @ObservationIgnored private let droneMix = AVAudioMixerNode()
    @ObservationIgnored private let drone = TanpuraDrone(tuning: TanpuraTuning(tonicMidi: 61, firstString: .pa))
    @ObservationIgnored private var graphBuilt = false
    @ObservationIgnored private var samplerLoaded = false
    @ObservationIgnored private var configObserver: NSObjectProtocol?

    @ObservationIgnored private let midiQueue = DispatchQueue(
        label: "com.harshagrawal.pancham.playback.midi",
        qos: .userInteractive
    )
    @ObservationIgnored private var schedulerGeneration: UInt64 = 0
    @ObservationIgnored private var activeTimer: DispatchSourceTimer?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?

    /// Held until playback ends: a sync can replace the editor's composition while this one is playing.
    @ObservationIgnored private var activeComposition: Composition?
    @ObservationIgnored private var scoreBPM: Double = PlaybackEngine.defaultBPM
    @ObservationIgnored private var compiled = CompiledTimeline()
    @ObservationIgnored private var playbackStartHostTime: DispatchTime = .now()
    @ObservationIgnored private var playbackStartOffset: Double = 0
    @ObservationIgnored private var pausedOffset: Double = 0

    var effectiveBPM: Double {
        min(Self.maxBPM, max(Self.minBPM, tempoOverride ?? scoreBPM))
    }

    init() {
        setupGraph()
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
        activeTimer?.cancel()
        engine.stop()
    }

    // MARK: - Audio Graph Setup

    private func setupGraph() {
        guard !graphBuilt else { return }
        // De-box EQ + gentle air shelf + concert-hall stereo reverb on melody only (metronome stays dry).
        let hp = melodyEQ.bands[0]
        hp.filterType = .highPass
        hp.frequency = 65
        hp.bypass = false

        let debox = melodyEQ.bands[1]
        debox.filterType = .parametric
        debox.frequency = 360
        debox.bandwidth = 1.1
        debox.gain = -3.5
        debox.bypass = false

        let air = melodyEQ.bands[2]
        air.filterType = .highShelf
        air.frequency = 4800
        air.gain = 2.5
        air.bypass = false

        melodyReverb.loadFactoryPreset(.mediumHall2)
        melodyReverb.wetDryMix = 24

        engine.attach(melodySampler)
        engine.attach(melodyEQ)
        engine.attach(melodyReverb)
        tablaReverb.loadFactoryPreset(.mediumRoom)
        tablaReverb.wetDryMix = 12

        engine.attach(dayanSampler)
        engine.attach(bayanSampler)
        engine.attach(tablaMix)
        engine.attach(tablaReverb)
        engine.attach(metronomePlayer)
        engine.attach(melodyMix)
        engine.attach(metronomeMix)
        engine.attach(droneMix)

        engine.connect(melodySampler, to: melodyEQ, format: nil)
        engine.connect(melodyEQ, to: melodyReverb, format: nil)
        engine.connect(melodyReverb, to: melodyMix, format: nil)
        engine.connect(dayanSampler, to: tablaMix, format: nil)
        engine.connect(bayanSampler, to: tablaMix, format: nil)
        engine.connect(tablaMix, to: tablaReverb, format: nil)
        engine.connect(tablaReverb, to: engine.mainMixerNode, format: nil)
        engine.connect(metronomePlayer, to: metronomeMix, format: metronomeBuffers.format)
        engine.connect(melodyMix, to: engine.mainMixerNode, format: nil)
        engine.connect(metronomeMix, to: engine.mainMixerNode, format: nil)
        engine.connect(droneMix, to: engine.mainMixerNode, format: nil)

        applyVolumes()
        graphBuilt = true
    }

    /// False when the Mac runs no audio on the output.
    private func startDroneIfNeeded() -> Bool {
        guard droneEnabled, engine.isRunning else { return true }
        drone.connect(in: engine, to: droneMix)
        return drone.start()
    }

    private func ensureEngineRunning() -> Bool {
        setupGraph()
        if droneEnabled {
            drone.connect(in: engine, to: droneMix)
        }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                audioError = "Audio output failed to start: \(error.localizedDescription)"
                return false
            }
        }
        if !samplerLoaded {
            samplerLoaded = loadSamplerVoice(instrument)
            loadTabla()
        }
        guard metronomePlayer.isPlaying || PanchamStartPlayer(metronomePlayer), startDroneIfNeeded() else {
            shutDownForNoAudio()
            return false
        }
        audioError = nil
        return true
    }

    private func loadSamplerVoice(_ inst: Instrument) -> Bool {
        melodySampler.overallGain = inst.gainDB
        if let url = Bundle.main.url(forResource: inst.sf2Name, withExtension: "sf2") {
            do {
                try melodySampler.loadSoundBankInstrument(
                    at: url, program: 0,
                    bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                    bankLSB: UInt8(kAUSampler_DefaultBankLSB)
                )
                return true
            } catch {}
        }
        // Fallback to Apple GM Reed Organ if SoundFont missing
        let gmURL = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        do {
            try melodySampler.loadSoundBankInstrument(
                at: gmURL, program: 20,
                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                bankLSB: UInt8(kAUSampler_DefaultBankLSB)
            )
            return true
        } catch {
            audioError = "Couldn't load instrument soundbank."
            return false
        }
    }

    private func loadTabla() {
        guard let url = Bundle.main.url(forResource: "tabla", withExtension: "sf2") else { return }
        for sampler in [dayanSampler, bayanSampler] {
            sampler.overallGain = 7
            try? sampler.loadSoundBankInstrument(
                at: url, program: 0,
                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                bankLSB: UInt8(kAUSampler_DefaultBankLSB)
            )
        }
        tuneTabla()
    }

    private func tuneTabla() {
        dayanSampler.globalTuning = Float(tonicMidi - Self.recordedDayanSa) * 100
    }

    private func applyVolumes() {
        tablaMix.outputVolume = tablaVolume
        melodyMix.outputVolume = instrumentVolume
        metronomeMix.outputVolume = metronomeVolume
        droneMix.outputVolume = droneVolume
    }

    private func handleRouteChange() {
        samplerLoaded = false
        guard isPlaying, !isPaused else { return }
        if countdown != nil {               // the countdown starts the music itself
            if !ensureEngineRunning() { stop() }
            return
        }
        let resumeAt = currentPlaybackOffset()
        cancelScheduler()
        if ensureEngineRunning() {
            startScheduler(from: resumeAt)
        } else {
            holdPaused(at: resumeAt)
        }
    }

    /// Stops the players too: one that still counts as playing would not be started, or checked, next time.
    private func shutDownForNoAudio() {
        drone.stop()
        metronomePlayer.stop()
        engine.stop()
        audioError = Self.noAudioMessage
    }

    /// The Mac turned out to run no audio while music was under way.
    private func audioStopped() {
        guard countdown == nil else {       // nothing has played yet
            stop()
            shutDownForNoAudio()
            return
        }
        let offset = currentPlaybackOffset()
        cancelScheduler()
        shutDownForNoAudio()
        holdPaused(at: offset)
    }

    /// The audio stopped under the music: keep its place, so that Resume can carry on.
    private func holdPaused(at offset: Double) {
        silenceAllNotes()
        drone.stop()
        pausedOffset = offset
        isPlaying = false
        isPaused = true
    }

    // MARK: - Transport Controls

    func play(_ composition: Composition, withCountdown: Bool = true) {
        stop()
        activeComposition = composition
        scoreBPM = Self.parseBPM(composition.bpm) ?? Self.defaultBPM
        compiled = Self.compile(
            composition: composition,
            bpm: effectiveBPM,
            tonic: tonicMidi,
            beat: beat
        )
        guard compiled.totalDuration > 0 else { return }
        guard ensureEngineRunning() else { return }

        pausedOffset = 0
        isPaused = false
        isPlaying = true

        if withCountdown {
            startCountdown(from: 0)
        } else {
            startScheduler(from: 0)
        }
    }

    func pause() {
        if countdown != nil {
            countdownTask?.cancel()
            countdownTask = nil
            countdown = nil
            drone.stop()
            isPaused = true
            isPlaying = false
            return
        }
        guard isPlaying, !isPaused else { return }
        pausedOffset = currentPlaybackOffset()
        cancelScheduler()
        silenceAllNotes()
        drone.stop()
        isPlaying = false
        isPaused = true
    }

    func resume() {
        guard isPaused, let comp = activeComposition else { return }
        compiled = Self.compile(
            composition: comp,
            bpm: effectiveBPM,
            tonic: tonicMidi,
            beat: beat
        )
        guard ensureEngineRunning() else { return }
        isPaused = false
        isPlaying = true
        startScheduler(from: pausedOffset)
    }

    func togglePause(composition: Composition) {
        if countdown != nil || isPlaying {
            pause()
        } else if isPaused {
            resume()
        } else {
            play(composition, withCountdown: true)
        }
    }

    func restart(_ composition: Composition) {
        play(composition, withCountdown: true)
    }

    /// Plays on from a cell, also when the notation has already played to its end.
    func seek(_ composition: Composition, stepIndex: Int, cell: Int) {
        if activeComposition == nil {
            activeComposition = composition
            scoreBPM = Self.parseBPM(composition.bpm) ?? Self.defaultBPM
        }
        guard let comp = activeComposition else { return }
        let now = isPlaying && countdown == nil ? currentPlaybackOffset() : pausedOffset
        compiled = Self.compile(
            composition: comp,
            bpm: effectiveBPM,
            tonic: tonicMidi,
            beat: beat
        )
        guard let targetTime = compiled.timeFor(stepIndex: stepIndex, cell: cell, now: now) else { return }
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
        cancelScheduler()
        silenceAllNotes()
        guard ensureEngineRunning() else {
            holdPaused(at: targetTime)
            return
        }
        pausedOffset = targetTime
        isPaused = false
        isPlaying = true
        startScheduler(from: targetTime)
    }

    func stop() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
        cancelScheduler()
        silenceAllNotes()
        drone.stop()
        if metronomePlayer.isPlaying {
            metronomePlayer.stop()
        }
        if engine.isRunning {
            engine.pause()
        }
        isPlaying = false
        isPaused = false
        current = nil
        currentStep = nil
        pausedOffset = 0
        activeComposition = nil
    }

    // MARK: - Live Recompile & Tempo Mapping

    private func recompileInPlace() {
        guard let comp = activeComposition else { return }
        let playingNow = isPlaying && countdown == nil
        let offset = playingNow ? currentPlaybackOffset() : pausedOffset
        compiled = Self.compile(
            composition: comp,
            bpm: effectiveBPM,
            tonic: tonicMidi,
            beat: beat
        )
        if playingNow {
            cancelScheduler()
            silenceAllNotes()
            startScheduler(from: min(offset, compiled.totalDuration))
        }
    }

    private func applyTempoChange(oldBPM: Double) {
        guard let comp = activeComposition else { return }
        let newBPM = effectiveBPM
        let ratio = oldBPM / max(1, newBPM)
        let playingNow = isPlaying && countdown == nil
        let oldOffset = playingNow ? currentPlaybackOffset() : pausedOffset
        let newOffset = oldOffset * ratio

        compiled = Self.compile(
            composition: comp,
            bpm: newBPM,
            tonic: tonicMidi,
            beat: beat
        )
        pausedOffset = min(newOffset, compiled.totalDuration)
        if playingNow {
            cancelScheduler()
            silenceAllNotes()
            startScheduler(from: pausedOffset)
        }
    }

    // MARK: - Countdown & Dedicated Background Scheduler

    private func startCountdown(from offset: Double) {
        countdownTask?.cancel()
        let player = metronomePlayer
        let bufs = metronomeBuffers
        let useMetro = beat != .off
        countdownTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for n in [3, 2, 1] {
                self.countdown = n
                if useMetro && player.isPlaying {
                    player.scheduleBuffer(bufs.buffer(for: n == 1 ? .sam : .matra), at: nil, options: .interrupts, completionHandler: nil)
                }
                do {
                    try await Task.sleep(for: .milliseconds(700))
                } catch {
                    self.countdown = nil
                    return
                }
                if Task.isCancelled {
                    self.countdown = nil
                    return
                }
            }
            self.countdown = nil
            self.startScheduler(from: offset)
        }
    }

    private func currentPlaybackOffset() -> Double {
        let elapsedNs = DispatchTime.now().uptimeNanoseconds &- playbackStartHostTime.uptimeNanoseconds
        return max(0, playbackStartOffset + Double(elapsedNs) / 1_000_000_000.0)
    }

    private func cancelScheduler() {
        schedulerGeneration &+= 1
        let timer = activeTimer
        activeTimer = nil
        midiQueue.async {
            timer?.cancel()
        }
    }

    private func silenceAllNotes() {
        let samplers = [melodySampler, dayanSampler, bayanSampler]
        midiQueue.async {
            for note: UInt8 in 0...127 {
                for sampler in samplers { sampler.stopNote(note, onChannel: 0) }
            }
        }
    }

    private func startScheduler(from offset: Double) {
        cancelScheduler()
        let gen = schedulerGeneration
        let timeline = compiled
        let startHost = DispatchTime.now()
        playbackStartHostTime = startHost
        playbackStartOffset = offset

        let mSampler = melodySampler
        let dayan = dayanSampler
        let bayan = bayanSampler
        let mPlayer = metronomePlayer
        let mBufs = metronomeBuffers

        let midNotes: [UInt8] = timeline.spans
            .filter { $0.start < offset && offset < $0.end }
            .map(\.pitch)

        let events = timeline.events.filter { $0.time >= offset }
        let totalDur = timeline.totalDuration

        midiQueue.async { [weak self] in
            for pitch in midNotes {
                mSampler.startNote(pitch, withVelocity: 96, onChannel: 0)
            }

            var index = 0
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self?.midiQueue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))

            timer.setEventHandler { [weak self] in
                guard let self else {
                    timer.cancel()
                    return
                }
                let elapsedNs = DispatchTime.now().uptimeNanoseconds &- startHost.uptimeNanoseconds
                let nowOffset = offset + Double(elapsedNs) / 1_000_000_000.0

                var latestCursor: (Cursor, Int)? = nil
                while index < events.count && events[index].time <= nowOffset {
                    let ev = events[index]
                    index += 1
                    switch ev.action {
                    case .noteOn(let pitch, let vel):
                        mSampler.startNote(pitch, withVelocity: vel, onChannel: 0)
                    case .noteOff(let pitch):
                        mSampler.stopNote(pitch, onChannel: 0)
                    case .tabla(let strokes, let damping):
                        for stroke in damping {
                            (stroke.drum == .dayan ? dayan : bayan).stopNote(stroke.key, onChannel: 0)
                        }
                        for stroke in strokes {
                            (stroke.drum == .dayan ? dayan : bayan)
                                .startNote(stroke.key, withVelocity: stroke.velocity, onChannel: 0)
                        }
                    case .metronome(let beat):
                        mPlayer.scheduleBuffer(mBufs.buffer(for: beat), at: nil, options: .interrupts, completionHandler: nil)
                    case .highlight(let cursor, let step):
                        latestCursor = (cursor, step)
                    }
                }

                if let (cursor, step) = latestCursor {
                    Task { @MainActor [weak self] in
                        guard let self, self.schedulerGeneration == gen else { return }
                        if self.current != cursor { self.current = cursor }
                        if self.currentStep != step { self.currentStep = step }
                    }
                }

                if index >= events.count && nowOffset >= totalDur {
                    timer.cancel()
                    Task { @MainActor [weak self] in
                        guard let self, self.schedulerGeneration == gen else { return }
                        self.finishPlayback()
                    }
                }
            }

            Task { @MainActor [weak self] in
                guard let self, self.schedulerGeneration == gen else {
                    timer.cancel()
                    return
                }
                self.activeTimer = timer
            }
            timer.resume()
        }
    }

    private func finishPlayback() {
        activeTimer = nil
        silenceAllNotes()
        drone.stop()
        if metronomePlayer.isPlaying {
            metronomePlayer.stop()
        }
        if engine.isRunning {
            engine.pause()
        }
        isPlaying = false
        isPaused = false
        current = nil
        currentStep = nil
        pausedOffset = 0
        activeComposition = nil
    }

    // MARK: - Timeline Compilation

    struct NoteSpan: Sendable {
        let pitch: UInt8
        let start: Double
        let end: Double
    }

    enum ScheduledAction: Sendable {
        case noteOn(UInt8, UInt8)
        case noteOff(UInt8)
        /// A bol, and the strokes still ringing that the hands damp as they play it.
        case tabla([TablaStroke], damping: [TablaStroke])
        case metronome(MetronomeBeat)
        case highlight(Cursor, Int)
    }

    struct ScheduledEvent: Sendable {
        let time: Double
        let order: Int
        let action: ScheduledAction
    }

    struct CompiledTimeline: Sendable {
        var events: [ScheduledEvent] = []
        var spans: [NoteSpan] = []
        var totalDuration: Double = 0
        /// When each cell starts, once for every time its step is played.
        var cellStartTimes: [String: [Double]] = [:]

        /// Stays in the repeat being played at `now`; any other step starts from its first time through.
        func timeFor(stepIndex: Int, cell: Int, now: Double) -> Double? {
            guard let starts = cellStartTimes["\(stepIndex):\(cell)"], let first = starts.first else { return nil }
            let passes = cellStartTimes["\(stepIndex):0"] ?? []
            guard let last = passes.last, let pass = passes.lastIndex(where: { $0 <= now }), starts.indices.contains(pass) else {
                return first
            }
            let passLength = passes.count > 1 ? passes[1] - passes[0] : totalDuration
            return now < last + passLength ? starts[pass] : first
        }
    }

    nonisolated static func parseBPM(_ raw: String) -> Double? {
        let digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(digits), v > 0 else { return nil }
        return min(maxBPM, max(minBPM, v))
    }

    static func compile(
        composition: Composition,
        bpm: Double,
        tonic: Int,
        beat: Beat
    ) -> CompiledTimeline {
        let beatDur = 60.0 / max(1, bpm)
        let units = composition.performanceUnits()
        let markers = composition.taal.markers
        let theka = beat == .tabla ? composition.taal.theka : []

        var notes: [(pitch: UInt8, start: Double, dur: Double)] = []
        var events: [ScheduledEvent] = []
        var cellStartTimes: [String: [Double]] = [:]
        var cursorTime: Double = 0
        var lastNoteIndex: Int? = nil
        var matra = 0
        var ringing: [TablaStroke] = []

        for unit in units {
            guard composition.sections.indices.contains(unit.section),
                  composition.sections[unit.section].lines.indices.contains(unit.line) else { continue }
            let line = composition.sections[unit.section].lines[unit.line]
            let cellCount = line.cells.count

            for ci in 0..<cellCount {
                let cellStart = cursorTime
                cellStartTimes["\(unit.stepIndex):\(ci)", default: []].append(cellStart)

                events.append(ScheduledEvent(
                    time: cellStart,
                    order: 1,
                    action: .highlight(Cursor(section: unit.section, line: unit.line, cell: ci), unit.stepIndex)
                ))

                let marker = ci < markers.count ? markers[ci] : ""
                if ci < theka.count {
                    let strokes = theka[ci].strokes(marker: marker, beat: matra)
                    if !strokes.isEmpty {
                        // The bass alone leaves the dayan ringing; any other bol damps both drums.
                        let bassAlone = strokes.allSatisfy { $0.drum == .bayan }
                        let damping = bassAlone ? ringing.filter { $0.drum == .bayan } : ringing
                        events.append(ScheduledEvent(time: cellStart, order: 2, action: .tabla(strokes, damping: damping)))
                        ringing = ringing.filter { !damping.contains($0) } + strokes
                    }
                } else if beat == .click {
                    events.append(ScheduledEvent(
                        time: cellStart,
                        order: 2,
                        action: .metronome(MetronomeBeat.classify(marker: marker))
                    ))
                }

                let text = line.cells[ci].text.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    lastNoteIndex = nil
                } else {
                    let tokens = text.split(whereSeparator: { $0.isWhitespace })
                    let subDur = beatDur / Double(max(1, tokens.count))
                    for (ti, tok) in tokens.enumerated() {
                        let tStart = cellStart + Double(ti) * subDur
                        switch SwaraPitch.classify(tok, tonic: tonic) {
                        case .note(let pitch):
                            notes.append((pitch: pitch, start: tStart, dur: subDur))
                            lastNoteIndex = notes.count - 1
                        case .sustain:
                            if let idx = lastNoteIndex {
                                notes[idx].dur += subDur
                            }
                        case .rest:
                            lastNoteIndex = nil
                        }
                    }
                }
                cursorTime += beatDur
                matra += 1
            }
        }

        // Convert note spans to noteOn/noteOff with a 20ms re-articulation gap before repeated pitches.
        var spans: [NoteSpan] = []
        spans.reserveCapacity(notes.count)
        for i in notes.indices {
            let n = notes[i]
            var end = n.start + n.dur
            if i + 1 < notes.count, notes[i + 1].pitch == n.pitch {
                let nextStart = notes[i + 1].start
                if nextStart - end < 0.020 {
                    end = max(n.start + 0.015, nextStart - 0.020)
                }
            }
            spans.append(NoteSpan(pitch: n.pitch, start: n.start, end: end))
            events.append(ScheduledEvent(time: n.start, order: 3, action: .noteOn(n.pitch, 96)))
            events.append(ScheduledEvent(time: end, order: 0, action: .noteOff(n.pitch)))
        }

        events.sort {
            if $0.time != $1.time { return $0.time < $1.time }
            return $0.order < $1.order
        }

        return CompiledTimeline(
            events: events,
            spans: spans,
            totalDuration: cursorTime,
            cellStartTimes: cellStartTimes
        )
    }
}
