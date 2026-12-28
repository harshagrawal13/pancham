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

/// Plays a notation on the sitar, with tabla or a click and the tanpura, using Apple's native CoreAudio
/// `AVAudioUnitSampler` and `AVAudioPlayerNode`.
@MainActor @Observable
final class PlaybackEngine {
    struct Cursor: Equatable, Sendable {
        let section: Int
        let line: Int
        let cell: Int
    }

    /// Where in the piece the music was when it could be heard.
    struct Stretch: Sendable {
        /// Seconds on the host's clock, with the delay of the output (long over Bluetooth) counted in.
        let heardAt: Double
        /// Matras from the start of the piece.
        let matra: Double
        let bpm: Double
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
    /// How often a looped line is played before the music ends: over a quarter of an hour.
    static let loopRepeats = 250
    /// The Sa of the dayan recorded in `tabla.sf2` (C#4).
    static let recordedDayanSa = 61

    // MARK: - Observable Transport State

    private(set) var isPlaying: Bool = false
    private(set) var isPaused: Bool = false
    private(set) var countdown: Int? = nil
    private(set) var current: Cursor? = nil
    private(set) var currentStep: Int? = nil
    /// The line that `current` is on. It changes once a line, so a page can follow it without watching every matra.
    private(set) var currentRow: Composition.Row? = nil
    private(set) var audioError: String? = nil

    // MARK: - Reactive Settings

    var tonicMidi: Int = 61 {
        didSet {
            if tonicMidi != oldValue {
                drone.tuning = TanpuraTuning(tonicMidi: tonicMidi, firstString: firstString)
                tuneTabla()
                recompileInPlace()
            }
        }
    }

    var firstString: TanpuraTuning.FirstString = .pa {
        didSet {
            if firstString != oldValue { drone.tuning = TanpuraTuning(tonicMidi: tonicMidi, firstString: firstString) }
        }
    }

    var tempoOverride: Double? = nil {
        didSet {
            if tempoOverride != oldValue {
                applyTempoChange(oldBPM: oldValue ?? scoreBPM)
            }
        }
    }

    /// The step played over and over, for practising one line. Nil plays the whole piece.
    private(set) var loopedStep: Int? = nil

    var beat: Beat = .tabla {
        didSet {
            if beat != oldValue {
                recompileInPlace()
            }
        }
    }

    var sitarEnabled: Bool = true {
        didSet { applyVolumes() }
    }

    var sitarVolume: Float = 0.85 {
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
    @ObservationIgnored private let sitarSampler = AVAudioUnitSampler()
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
    @ObservationIgnored private var auditionTask: Task<Void, Never>?

    /// Held until playback ends: a sync can replace the editor's composition while this one is playing.
    @ObservationIgnored private var activeComposition: Composition?
    /// Riyaz counts in at its own tempo.
    @ObservationIgnored private var countsInTime = false

    /// A stretch of music that began, or nil when it stopped. A seek or a new tempo ends one and begins another.
    @ObservationIgnored var onStretch: ((Stretch?) -> Void)?
    /// The piece played to its end.
    @ObservationIgnored var onFinish: (() -> Void)?
    /// Everything the engine sends to the speaker, as it does so. Called on an audio thread.
    @ObservationIgnored var onOutput: AVAudioNodeTapBlock? {
        didSet { tapOutput() }
    }
    @ObservationIgnored private var outputTapped = false
    private var scoreBPM: Double = PlaybackEngine.defaultBPM
    @ObservationIgnored private var compiled = CompiledTimeline()
    @ObservationIgnored private var playbackStartHostTime: DispatchTime = .now()
    @ObservationIgnored private var playbackStartOffset: Double = 0
    @ObservationIgnored private var pausedOffset: Double = 0

    /// What the song or the alankars ask for, whatever tempo was chosen since.
    var writtenBPM: Double { min(Self.maxBPM, max(Self.minBPM, scoreBPM)) }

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

        engine.attach(sitarSampler)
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

        engine.connect(sitarSampler, to: melodyEQ, format: nil)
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

    private func tapOutput() {
        if outputTapped { engine.mainMixerNode.removeTap(onBus: 0) }
        outputTapped = onOutput != nil
        if let onOutput { engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: nil, block: onOutput) }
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
            samplerLoaded = loadSitar()
            loadTabla()
        }
        guard metronomePlayer.isPlaying || PanchamStartPlayer(metronomePlayer), startDroneIfNeeded() else {
            shutDownForNoAudio()
            return false
        }
        audioError = samplerLoaded ? nil : "The sitar sound couldn't be loaded."
        return true
    }

    private func loadSitar() -> Bool {
        sitarSampler.overallGain = 6
        guard let url = Bundle.main.url(forResource: "sitar", withExtension: "sf2"),
              (try? sitarSampler.loadSoundBankInstrument(
                  at: url, program: 0,
                  bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                  bankLSB: UInt8(kAUSampler_DefaultBankLSB)
              )) != nil
        else { return false }
        return true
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
        melodyMix.outputVolume = sitarEnabled ? sitarVolume : 0
        metronomeMix.outputVolume = metronomeVolume
        droneMix.outputVolume = droneVolume
    }

    private func handleRouteChange() {
        samplerLoaded = false
        tapOutput()             // the new output may run at another rate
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

    /// Shows the tempo that `composition` will play at, before it does.
    func cue(_ composition: Composition) {
        stop()
        scoreBPM = Self.parseBPM(composition.bpm) ?? Self.defaultBPM
    }

    /// Starts at `matra`, counted from the first cell, or at the beginning.
    func play(_ composition: Composition, withCountdown: Bool = true, countsInTime: Bool = false, from matra: Int = 0) {
        stop()
        activeComposition = composition
        self.countsInTime = countsInTime
        scoreBPM = Self.parseBPM(composition.bpm) ?? Self.defaultBPM
        compiled = Self.compile(
            composition: composition,
            bpm: effectiveBPM,
            tonic: tonicMidi,
            beat: beat,
            loopedStep: loopedStep
        )
        guard compiled.totalDuration > 0 else { return }
        guard ensureEngineRunning() else { return }

        pausedOffset = Double(matra) * 60 / effectiveBPM
        isPaused = false
        isPlaying = true

        if withCountdown {
            startCountdown()
        } else {
            startScheduler(from: pausedOffset)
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
            beat: beat,
            loopedStep: loopedStep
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
            beat: beat,
            loopedStep: loopedStep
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

    /// Stays on one step until told otherwise. Music that is on that step carries on from the same matra, without
    /// missing a beat; on any other, it moves there.
    func loop(_ step: Int?) {
        guard step != loopedStep else { return }
        let playing = isPlaying && countdown == nil
        let asked = DispatchTime.now()
        let offset = playing ? currentPlaybackOffset() : pausedOffset
        let place = compiled.place(at: offset)
        loopedStep = step
        guard let comp = activeComposition else { return }
        compiled = Self.compile(composition: comp, bpm: effectiveBPM, tonic: tonicMidi, beat: beat, loopedStep: step)
        guard let target = step ?? place?.step else { return }
        let carriesOn = target == place?.step
        guard let start = compiled.timeFor(stepIndex: target, cell: carriesOn ? place?.cell ?? 0 : 0, now: 0) else { return }
        pausedOffset = start + (carriesOn ? place?.elapsed ?? 0 : 0)
        if playing {
            cancelScheduler()
            silenceAllNotes()
            startScheduler(from: pausedOffset, at: carriesOn ? asked : nil)
        }
    }

    /// Sounds one swara as it is written, while nothing is playing.
    func audition(_ token: String) {
        guard !isPlaying, case .note(let pitch) = SwaraPitch.classify(Substring(token), tonic: tonicMidi) else { return }
        auditionTask?.cancel()
        let hadDrone = droneEnabled
        droneEnabled = false            // only the note, not the tanpura with it
        let running = ensureEngineRunning()
        droneEnabled = hadDrone
        guard running else { return }
        silenceAllNotes()
        let sitar = sitarSampler
        let due = DispatchTime.now() + Self.quiet + 0.005
        midiQueue.async { sitar.schedule(.on(pitch, 96), at: sitar.sampleTime(at: due)) }
        auditionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard let self, !Task.isCancelled, !self.isPlaying else { return }
            self.silenceAllNotes()
            self.pauseEngine()
        }
    }

    func stop() {
        auditionTask?.cancel()
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
        cancelScheduler()
        silenceAllNotes()
        drone.stop()
        if metronomePlayer.isPlaying {
            metronomePlayer.stop()
        }
        pauseEngine()
        isPlaying = false
        isPaused = false
        current = nil
        currentStep = nil
        currentRow = nil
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
            beat: beat,
            loopedStep: loopedStep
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
            beat: beat,
            loopedStep: loopedStep
        )
        pausedOffset = min(newOffset, compiled.totalDuration)
        if playingNow {
            cancelScheduler()
            silenceAllNotes()
            startScheduler(from: pausedOffset)
        }
    }

    // MARK: - Countdown & Dedicated Background Scheduler

    private func startCountdown() {
        countdownTask?.cancel()
        let player = metronomePlayer
        let bufs = metronomeBuffers
        let useMetro = beat != .off
        // So that sam falls where the fourth count would.
        let count: Duration = countsInTime ? .seconds(60 / effectiveBPM) : .milliseconds(700)
        countdownTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for n in [3, 2, 1] {
                self.countdown = n
                if useMetro && player.isPlaying {
                    player.scheduleBuffer(bufs.buffer(for: n == 1 ? .sam : .matra), at: nil, options: .interrupts, completionHandler: nil)
                }
                do {
                    try await Task.sleep(for: count)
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
            self.startScheduler(from: self.pausedOffset)
        }
    }

    private func currentPlaybackOffset() -> Double {
        playbackStartOffset + max(0, playbackStartHostTime.secondsAgo)
    }

    private func cancelScheduler() {
        schedulerGeneration &+= 1
        let timer = activeTimer
        activeTimer = nil
        onStretch?(nil)
        midiQueue.async {
            timer?.cancel()
        }
    }

    /// Sounds are handed to the samplers this many seconds early, stamped with the sample they fall on. Played
    /// on the spot, each would wait for the next audio buffer and land up to a buffer off the beat.
    nonisolated private static let lead = 0.040
    /// Outlasts whatever was handed over before the scheduler stopped.
    nonisolated private static let quiet = lead + 0.010

    private func silenceAllNotes() {
        let samplers = [sitarSampler, dayanSampler, bayanSampler]
        let end = DispatchTime.now() + Self.quiet
        midiQueue.async {
            for sampler in samplers {
                let time = sampler.sampleTime(at: end)
                for note: UInt8 in 0...127 {
                    sampler.stopNote(note, onChannel: 0)
                    sampler.schedule(.off(note), at: time)
                }
            }
        }
        // A click handed over early can only be taken back by stopping its player.
        if metronomePlayer.isPlaying {
            midiQueue.sync {}       // the cancelled scheduler is done handing over
            metronomePlayer.stop()
            if engine.isRunning { _ = PanchamStartPlayer(metronomePlayer) }
        }
    }

    /// The first sound comes a moment after this is called. `moment` is when the music was at `offset`, if that has
    /// already passed: it then keeps its beat, and only what fell in between is played late.
    private func startScheduler(from offset: Double, at moment: DispatchTime? = nil) {
        cancelScheduler()
        let gen = schedulerGeneration
        let timeline = compiled
        let firstSound = DispatchTime.now() + Self.quiet + 0.005
        let startHost = moment ?? firstSound
        playbackStartHostTime = startHost
        playbackStartOffset = offset
        onStretch?(Stretch(heardAt: AVAudioTime.seconds(forHostTime: startHost.rawValue) + engine.outputNode.presentationLatency,
                           matra: offset * effectiveBPM / 60, bpm: effectiveBPM))

        let sitar = sitarSampler
        let dayan = dayanSampler
        let bayan = bayanSampler
        let clicks = metronomePlayer
        let clickBuffers = metronomeBuffers

        let midNotes: [UInt8] = timeline.spans
            .filter { $0.start < offset - 1e-6 && offset < $0.end }
            .map(\.pitch)

        var sounds: [EventCursor<ScheduledAction>.Event] = []
        var highlights: [EventCursor<(Cursor, Int)>.Event] = []
        for event in timeline.events {
            if case .highlight(let cursor, let step) = event.action {
                highlights.append((event.time, (cursor, step)))
            } else {
                sounds.append((event.time, event.action))
            }
        }
        var soundCursor = EventCursor(sounds, duration: timeline.totalDuration, from: offset)
        var highlightCursor = EventCursor(highlights, duration: timeline.totalDuration, from: offset)

        midiQueue.async { [weak self] in
            for pitch in midNotes {
                sitar.schedule(.on(pitch, 96), at: sitar.sampleTime(at: firstSound))
            }

            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self?.midiQueue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))

            timer.setEventHandler { [weak self] in
                guard let self else {
                    timer.cancel()
                    return
                }
                let elapsed = startHost.secondsAgo

                soundCursor.advance(to: elapsed + Self.lead) { action, time in
                    let due = max(startHost + time, firstSound)
                    switch action {
                    case .noteOn(let pitch, let velocity):
                        sitar.schedule(.on(pitch, velocity), at: sitar.sampleTime(at: due))
                    case .noteOff(let pitch):
                        sitar.schedule(.off(pitch), at: sitar.sampleTime(at: due))
                    case .tabla(let strokes, let damping):
                        let dayanTime = dayan.sampleTime(at: due), bayanTime = bayan.sampleTime(at: due)
                        func play(_ message: AVAudioUnitSampler.Message, on drum: TablaStroke.Drum) {
                            drum == .dayan ? dayan.schedule(message, at: dayanTime) : bayan.schedule(message, at: bayanTime)
                        }
                        for stroke in damping { play(.off(stroke.key), on: stroke.drum) }
                        for stroke in strokes { play(.on(stroke.key, stroke.velocity), on: stroke.drum) }
                    case .metronome(let beat):
                        clicks.scheduleBuffer(
                            clickBuffers.buffer(for: beat),
                            at: AVAudioTime(hostTime: due.rawValue),
                            options: [],
                            completionHandler: nil
                        )
                    case .highlight:
                        break
                    }
                }

                var latestCursor: (Cursor, Int)? = nil
                highlightCursor.advance(to: elapsed) { place, _ in latestCursor = place }
                if let (cursor, step) = latestCursor {
                    Task { @MainActor [weak self] in
                        guard let self, self.schedulerGeneration == gen else { return }
                        if self.current != cursor { self.current = cursor }
                        if self.currentStep != step { self.currentStep = step }
                        let row = Composition.Row(section: cursor.section, line: cursor.line)
                        if self.currentRow != row { self.currentRow = row }
                    }
                }

                if soundCursor.isFinished(at: elapsed) {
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

    private func pauseEngine() {
        guard engine.isRunning else { return }
        engine.pause()
        // Or whatever was still ringing would be heard when the engine next runs.
        for node in [sitarSampler, dayanSampler, bayanSampler, melodyReverb, tablaReverb] { node.reset() }
    }

    private func finishPlayback() {
        activeTimer = nil
        onStretch?(nil)
        silenceAllNotes()
        drone.stop()
        if metronomePlayer.isPlaying {
            metronomePlayer.stop()
        }
        pauseEngine()
        isPlaying = false
        isPaused = false
        current = nil
        currentStep = nil
        currentRow = nil
        pausedOffset = 0
        activeComposition = nil
        onFinish?()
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

        /// The cell being played at `time`, and how long it has been playing.
        func place(at time: Double) -> (step: Int, cell: Int, elapsed: Double)? {
            for event in events.reversed() {
                guard case .highlight(let cursor, let step) = event.action, event.time <= time + 1e-6 else { continue }
                return (step, cursor.cell, max(0, time - event.time))
            }
            return nil
        }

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
        beat: Beat,
        loopedStep: Int?
    ) -> CompiledTimeline {
        let beatDur = 60.0 / max(1, bpm)
        var units = composition.performanceUnits()
        if let unit = units.first(where: { $0.stepIndex == loopedStep }) {
            units = Array(repeating: unit, count: Self.loopRepeats)
        }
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

private extension DispatchTime {
    /// Negative for a time still to come.
    var secondsAgo: Double {
        Double(Int64(bitPattern: DispatchTime.now().uptimeNanoseconds &- uptimeNanoseconds)) / 1_000_000_000
    }
}

private extension AVAudioUnitSampler {
    enum Message {
        case on(UInt8, UInt8)
        case off(UInt8)
    }

    /// The sample that plays at a moment, or "at once" before the first buffer has been rendered.
    func sampleTime(at moment: DispatchTime) -> AUEventSampleTime {
        guard let last = lastRenderTime, last.isSampleTimeValid, last.isHostTimeValid else { return AUEventSampleTimeImmediate }
        let seconds = AVAudioTime.seconds(forHostTime: moment.rawValue) - AVAudioTime.seconds(forHostTime: last.hostTime)
        return last.sampleTime + AUEventSampleTime(seconds * last.sampleRate)
    }

    func schedule(_ message: Message, at time: AUEventSampleTime) {
        let bytes: [UInt8] = switch message {
        case .on(let key, let velocity): [0x90, key, velocity]
        case .off(let key):              [0x80, key, 0]
        }
        auAudioUnit.scheduleMIDIEventBlock?(time, 0, bytes.count, bytes)
    }
}
