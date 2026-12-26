import Foundation
import Observation

/// The practice that the sidebar, the stage and the sound bar share: which alankar is on, or the tanpura alone or
/// with the tabla, or how it has gone, in one session or over time.
@MainActor @Observable
final class RiyazSession {
    enum Page: String {
        case alankar, tanpura, theka, practice, breakdown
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
    /// Called when a session that was left for a song has been graded.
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
    @ObservationIgnored private var otherSounds: (beat: PlaybackEngine.Beat, tanpura: Bool)?
    @ObservationIgnored private var songTempo: Double?
    @ObservationIgnored private var songSa = 61

    private enum Keys {
        static let page = "riyazPage", sa = "riyazSa", bpm = "riyazBPM", breakdown = "riyazBreakdown"
    }

    static let taal = TaalID.teentaal

    init(playback: PlaybackEngine, tuner: TunerEngine, log: PracticeLog) {
        self.log = log
        self.playback = playback
        self.tuner = tuner
        let defaults = UserDefaults.standard
        page = defaults.string(forKey: Keys.page).flatMap(Page.init(rawValue:)) ?? .alankar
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

    func open() {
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
        playback.cue(composition)
        tune()
        tuner.droneOn = false
        playback.onFinish = { [weak self] in
            guard let self else { return }
            page == .theka ? playTheka() : finish()
        }
        chooseSounds()
    }

    /// Leaves for a song. A session with enough singing in it is graded all the same.
    func close() {
        guard isOpen else { return }
        playback.stop()
        if hasSung {
            finish()
        } else {
            setAside()
        }
        isOpen = false
        chooseSounds()
        playback.onFinish = nil
        tuner.end()
        playback.tempoOverride = songTempo
        playback.tonicMidi = songSa
    }

    func keepTempo() {
        guard isOpen else { return }
        UserDefaults.standard.set(playback.tempoOverride ?? Double(AlankarSession.bpm), forKey: Keys.bpm)
    }

    func showTanpura() {
        guard !isGrading else { return }
        playback.stop()
        if hasSung {
            finish()
        } else {
            setAside()
            tuner.droneOn = false           // it waits for Play, like everything else
            show(.tanpura)
        }
    }

    func showTheka() {
        guard !isGrading, page != .theka else { return }
        playback.stop()
        if hasSung {
            finish()
        } else {
            setAside()
            show(.theka)
        }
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
        if page != .practice, page != .breakdown { UserDefaults.standard.set(page.rawValue, forKey: Keys.page) }
        chooseSounds()
    }

    /// The theka is for the tabla and the tanpura, whatever the songs and alankars are played with.
    private func chooseSounds() {
        if isOpen, page == .theka {
            guard otherSounds == nil else { return }
            otherSounds = (playback.beat, playback.droneEnabled)
            playback.beat = .tabla
            playback.droneEnabled = true
        } else if let sounds = otherSounds {
            otherSounds = nil
            playback.beat = sounds.beat
            playback.droneEnabled = sounds.tanpura
        }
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
        if page == .tanpura {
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
            show(result)
            if !isOpen { onLateBreakdown?() }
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
