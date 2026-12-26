import Foundation
import Observation

/// What the Tanpura and Riyaz modes share with the sound bar: the tanpura alone, with the tabla or with a voice, or
/// which alankar is on and how the sessions have gone.
@MainActor @Observable
final class RiyazSession {
    enum Page: String {
        case alankar, tanpura, theka, voice, practice, breakdown

        /// The pages of the Tanpura mode. The others are riyaz.
        var isTanpura: Bool { self == .theka || usesTuner }
        /// Where the tanpura comes from the tuner and not from the player.
        var usesTuner: Bool { self == .tanpura || self == .voice }
    }

    let playback: PlaybackEngine
    let tuner: TunerEngine
    let listener = RiyazListener()

    private(set) var isOpen = false
    private(set) var page: Page
    /// Every session so far.
    let log: PracticeLog
    /// The breakdown on the page: of the session that just ended, or of an earlier one.
    private(set) var breakdown: Breakdown?
    /// It came while something else was on, so the riyaz opens on it.
    @ObservationIgnored private var isUnseen = false
    /// Called when a session that was left for another mode has been graded.
    @ObservationIgnored var onLateBreakdown: (() -> Void)?

    /// One Sa for the whole practice.
    var sa: Int {
        didSet {
            UserDefaults.standard.set(sa, forKey: Keys.sa)
            if isOpen { tune() }
        }
    }

    /// The matra to start from. Once the music plays, it decides what is shown.
    private var chosen = 0
    @ObservationIgnored private var began = Date.now
    @ObservationIgnored private let composition = AlankarSession.composition()
    /// Teentaal for the tanpura and tabla alone. At the end it starts over.
    @ObservationIgnored private let theka = RiyazSession.taal.thekaAlone(cycles: 500, bpm: AlankarSession.bpm)
    /// What the beat and tanpura were set to before the theka turned both on.
    @ObservationIgnored private var otherSounds: (beat: PlaybackEngine.Beat, tanpura: Bool, volume: Float)?
    /// Whether the tuner that is running also listens. Nil while it is off.
    @ObservationIgnored private var tunerHears: Bool?
    @ObservationIgnored private var songTempo: Double?
    @ObservationIgnored private var songSa = 61

    private enum Keys {
        static let tanpura = "tanpuraPage", sa = "riyazSa", bpm = "riyazBPM", breakdown = "riyazBreakdown"
    }

    static let taal = TaalID.teentaal

    init(playback: PlaybackEngine, tuner: TunerEngine, log: PracticeLog) {
        self.log = log
        self.playback = playback
        self.tuner = tuner
        let defaults = UserDefaults.standard
        page = .alankar
        sa = defaults.object(forKey: Keys.sa) as? Int ?? 61
    }

    /// Earlier versions kept only the last breakdown, in the preferences.
    private func adoptOldBreakdown() {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: Keys.breakdown) else { return }
        if let old = try? JSONDecoder().decode(Breakdown.self, from: data), old.score != nil {
            log.keep(PracticeSession(start: old.date, seconds: nil, bpm: old.bpm, breakdown: old))
            if log.couldNotSave { return }
        }
        defaults.removeObject(forKey: Keys.breakdown)
    }

    /// Whether the breakdown on the page is of the last session, whose tempo the next one follows.
    var isLatest: Bool { breakdown == log.sessions.last?.breakdown }

    // MARK: - What is on

    /// The matra of the alankars being played, counted from the start of the session. Nil before anything is.
    var matra: Int? {
        guard page != .theka, let row = playback.currentStep, let cell = playback.current?.cell else { return nil }
        return row * Self.taal.matras + cell
    }

    /// The place in `AlankarSession.passes`.
    var pass: Int { AlankarSession.index(atMatra: matra ?? chosen) }

    var isGrading: Bool { listener.state == .grading }

    /// Whether there is a session to finish.
    var isListening: Bool { listener.state == .listening }

    /// Why this session won't be graded.
    var trouble: String? {
        guard isListening else { return nil }
        return switch listener.trouble {
        case nil: nil
        case .notAllowed: "Not graded: the microphone is off in System Settings"
        case .noMicrophone: "Not graded: no microphone"
        }
    }

    /// Someone who has sung for a while wants to hear how it went, however they stop.
    private var hasSung: Bool { isListening && listener.trouble == nil && listener.matras >= 2 * Breakdown.enoughNotes }

    // MARK: - Coming and going

    /// The riyaz: the breakdown that came in the meantime, or else the alankars.
    func openRiyaz() {
        guard !isOpen || page.isTanpura else { return }
        open()
        tuner.droneOn = false
        playback.stop()
        show(isUnseen ? .breakdown : .alankar)
        if page == .alankar { playback.cue(composition) }
    }

    /// The tanpura as it was last used, or in the way asked for. What was sounding goes on.
    func openTanpura(_ next: Page? = nil) {
        let next = next ?? UserDefaults.standard.string(forKey: Keys.tanpura).flatMap(Page.init(rawValue:)) ?? .tanpura
        guard !isOpen || page != next else { return }
        open()
        let goesOn = page == .theka ? playback.isPlaying : page.usesTuner && tuner.droneOn
        leaveSession()
        tuner.droneOn = goesOn && next.usesTuner
        UserDefaults.standard.set(next.rawValue, forKey: Keys.tanpura)
        show(next)
        if next == .theka { goesOn ? playTheka() : playback.cue(theka) }        // the bar shows its tempo
    }

    private func open() {
        guard !isOpen else { return }
        isOpen = true
        log.load()
        adoptOldBreakdown()
        songTempo = playback.tempoOverride
        songSa = playback.tonicMidi
        playback.stop()
        playback.loop(nil)
        let bpm = UserDefaults.standard.object(forKey: Keys.bpm) as? Double ?? Double(AlankarSession.bpm)
        playback.tempoOverride = bpm == Double(AlankarSession.bpm) ? nil : bpm
        tune()
        page = .alankar
        tuner.droneOn = false
        playback.onFinish = { [weak self] in
            guard let self else { return }
            page == .theka ? playTheka() : finish()
        }
    }

    /// A session with enough singing in it is graded, however it is left.
    private func leaveSession() {
        playback.stop()
        if hasSung {
            finish()
        } else {
            setAside()
        }
    }

    /// Leaves for the songs.
    func close() {
        guard isOpen else { return }
        leaveSession()
        tuner.droneOn = false
        isOpen = false
        chooseSounds()
        playback.onFinish = nil
        playback.tempoOverride = songTempo
        playback.tonicMidi = songSa
    }

    func keepTempo() {
        guard isOpen else { return }
        UserDefaults.standard.set(playback.tempoOverride ?? Double(AlankarSession.bpm), forKey: Keys.bpm)
    }

    func showPractice() {
        guard !isGrading else { return }
        playback.stop()
        if hasSung {
            finish()
        } else {
            setAside()
            show(.practice)
        }
    }

    func show(_ breakdown: Breakdown) {
        self.breakdown = breakdown
        show(.breakdown)
    }

    private func show(_ page: Page) {
        self.page = page
        if page == .breakdown { isUnseen = false }
        chooseSounds()
    }

    /// The theka is for the tabla and the tanpura, whatever the songs and alankars are played with.
    private func chooseSounds() {
        if isOpen, page == .theka {
            guard otherSounds == nil else { return }
            otherSounds = (playback.beat, playback.droneEnabled, playback.droneVolume)
            playback.beat = .tabla
            playback.droneEnabled = true
            playback.droneVolume = tuner.droneVolume        // adding the tabla leaves the tanpura as it was
            playback.firstString = tuner.topString
        } else if let sounds = otherSounds {
            otherSounds = nil
            tuner.droneVolume = playback.droneVolume
            playback.beat = sounds.beat
            playback.droneEnabled = sounds.tanpura
            playback.droneVolume = sounds.volume
            playback.firstString = .pa
        }
        let hears = isOpen && page.usesTuner ? page == .voice : nil
        guard hears != tunerHears else { return }
        if tunerHears != nil { tuner.end() }
        tunerHears = hears
        if let hears { tuner.begin(withVoice: hears) }
    }

    /// The sitar and tabla reach one octave of Sas, so they play the same note in the octave they have.
    private func tune() {
        tuner.tonicMidi = sa
        let lowest = PlaybackEngine.tonicRange.lowerBound
        playback.tonicMidi = lowest + ((sa - lowest) % 12 + 12) % 12
    }

    // MARK: - Practice

    /// Carries on from there while the music plays; otherwise only shows it, for Play to start from.
    func go(to matra: Int) {
        guard !isGrading else { return }
        let playing = playback.isPlaying && playback.countdown == nil && page == .alankar
        chosen = matra
        if !playing { playback.stop() }
        show(.alankar)
        if playing {
            let (row, cell) = matra.quotientAndRemainder(dividingBy: Self.taal.matras)
            playback.seek(composition, stepIndex: row, cell: cell)
        }
    }

    func go(toAlankar alankar: Int) {
        go(to: AlankarSession.passes[AlankarSession.firstPass(of: alankar)].start)
    }

    func togglePlay() {
        if page.usesTuner {
            tuner.droneOn.toggle()
        } else if playback.isPlaying || playback.isPaused {
            playback.togglePause(composition: composition)
        } else if page == .theka {
            playTheka()
        } else {
            start()
        }
    }

    private func playTheka() {
        playback.play(theka, withCountdown: false)
    }

    private func start() {
        guard !isGrading else { return }
        let from = chosen
        show(.alankar)
        if !isListening { began = .now }
        Task {
            await listener.start(with: playback) { [weak self] in self?.sa ?? 61 }
            // Left while macOS was asking about the microphone.
            guard isOpen, isListening, page == .alankar else {
                if isListening { listener.cancel(playback) }
                return
            }
            playback.play(composition, withCountdown: true, countsInTime: true, from: from)
        }
    }

    func finish() {
        guard isListening else { return }
        playback.stop()
        let sa = sa, ungraded = ungraded
        log.keep(ungraded)              // in case Pancham is closed during the grading
        Task {
            let result = await listener.finish(playback, sa: sa)
            log.keep(PracticeSession(id: ungraded.id, start: ungraded.start, seconds: ungraded.seconds,
                                     bpm: result.score == nil ? ungraded.bpm : result.bpm, breakdown: result))
            if isOpen, !page.isTanpura {
                show(result)
            } else {
                breakdown = result
                isUnseen = true
                onLateBreakdown?()
            }
        }
    }

    /// Ends a session that won't be graded. It was practice all the same.
    func setAside() {
        guard isListening else { return }
        playback.stop()
        let ungraded = ungraded
        listener.cancel(playback)
        log.keep(ungraded)
    }

    /// The session so far. The music has to have stopped.
    private var ungraded: PracticeSession {
        PracticeSession(start: began, seconds: Int(listener.seconds), bpm: Int(playback.effectiveBPM.rounded()), breakdown: nil)
    }
}
