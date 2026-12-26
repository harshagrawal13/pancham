import Foundation
import Observation

/// The practice that the sidebar, the stage and the sound bar share: which alankar is on, or the tanpura alone, or
/// how it has gone, in one session or over time.
@MainActor @Observable
final class RiyazSession {
    enum Page: Equatable {
        case alankar, tanpura, practice, breakdown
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
    @ObservationIgnored private var songTempo: Double?
    @ObservationIgnored private var songSa = 61

    private enum Keys {
        static let onTanpura = "riyazOnTanpura", sa = "riyazSa", bpm = "riyazBPM", breakdown = "riyazBreakdown"
    }

    private static let matras = TaalID.teentaal.matras

    init(playback: PlaybackEngine, tuner: TunerEngine, log: PracticeLog) {
        self.log = log
        self.playback = playback
        self.tuner = tuner
        let defaults = UserDefaults.standard
        page = defaults.bool(forKey: Keys.onTanpura) ? .tanpura : .alankar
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

    /// The matra being played, counted from the start of the session. Nil before anything is.
    var matra: Int? {
        guard let row = playback.currentStep, let cell = playback.current?.cell else { return nil }
        return row * Self.matras + cell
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
        playback.onFinish = { [weak self] in self?.finish() }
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
        if page == .alankar || page == .tanpura { UserDefaults.standard.set(page == .tanpura, forKey: Keys.onTanpura) }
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
        show(.alankar)
        if playing {
            let (row, cell) = matra.quotientAndRemainder(dividingBy: Self.matras)
            playback.seek(composition, stepIndex: row, cell: cell)
        } else {
            playback.stop()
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
        } else {
            start()
        }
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
