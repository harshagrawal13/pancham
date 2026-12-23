import Foundation

/// What a teacher would say after a session: how it went, what was good, which swaras and moves are weak, and what
/// to practise next. Everything in it comes from notes that were heard clearly.
struct Breakdown: Codable, Equatable, Sendable {
    struct Aspect: Codable, Equatable, Sendable {
        /// 0 to 100. Nil when too little was heard to say.
        let score: Int?
        let remark: String
    }

    struct Swar: Codable, Equatable, Sendable, Identifiable {
        let swar: Int
        let count: Int
        /// Cents above (or below) the range in which it sounds in tune. 0 anywhere inside it.
        let off: Double
        /// How far its landings usually fall from each other, in cents.
        let spread: Double
        let score: Int

        var id: Int { swar }
    }

    struct Move: Codable, Equatable, Sendable, Identifiable {
        /// Nil for a note begun after a rest.
        let from: Int?
        let to: Int
        let count: Int
        let score: Int
        /// The commonest fault, and how many of the arrivals had it.
        let fault: JudgedNote.Fault?
        let faulty: Int

        var id: String { "\(from.map(String.init) ?? "rest")>\(to)" }
        var name: String { from.map { "\(SwarName.of($0)) to \(SwarName.of(to))" } ?? "\(SwarName.of(to)) after a rest" }
    }

    let date: Date
    /// The tempo of most of the session.
    let bpm: Int
    /// Nil when too little was heard to grade.
    let score: Int?
    let headline: String
    let arrival: Aspect
    let hold: Aspect
    let consistency: Aspect
    let good: [String]
    /// The weakest moves, worst first.
    let weakMoves: [Move]
    let swaras: [Swar]
    let next: [String]
    /// How much could be judged, when that wasn't nearly everything.
    let caveat: String?
    /// A tempo to offer after a good session. It is never taken without asking.
    let suggestedBPM: Int?

    /// Fewer notes than this say little about a session.
    static let enoughNotes = 24
    /// And a faster tempo wants a few minutes of good singing at this one.
    static let enoughForTempo = 120
    static let tempoStep = 5

    static func grade(_ score: Int) -> String {
        switch score {
        case 88...: "Excellent"
        case 78..<88: "Good"
        case 62..<78: "Getting there"
        default: "Needs slow work"
        }
    }
}

extension Breakdown {
    /// Why nothing could be heard, when the reason is known.
    enum Trouble: Sendable {
        case noMicrophone, notAllowed
    }

    init(_ notes: [JudgedNote], date: Date = .now, trouble: Trouble? = nil) {
        let tempos = Dictionary(grouping: notes, by: { Int($0.bpm.rounded()) }).mapValues(\.count)
        let bpm = tempos.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? AlankarSession.bpm
        let sung = notes.compactMap { judged -> Sung? in
            guard case .sung(let centre, let arrival, let hold) = judged.outcome else { return nil }
            return Sung(note: judged.note, bpm: judged.bpm, centre: centre, arrival: arrival, hold: hold)
        }
        let missed = notes.filter { if case .missed = $0.outcome { true } else { false } }
        let heard = sung.count + missed.count
        self.date = date
        self.bpm = bpm

        guard heard >= Self.enoughNotes else {
            score = nil
            headline = "I couldn't hear enough of your voice to grade this one."
            arrival = Aspect(score: nil, remark: "")
            hold = arrival
            consistency = arrival
            (good, weakMoves, swaras, next) = ([], [], [], [])
            suggestedBPM = nil
            caveat = switch trouble {
            case .notAllowed: "Pancham isn't allowed to use the microphone. Turn it on in System Settings, under Privacy & Security, Microphone."
            case .noMicrophone: "No microphone could be started. If the lid is closed, the Mac's own microphone is off."
            case nil where 60 / Double(bpm) < NoteJudge.shortestNote: "At \(bpm) BPM the notes are too short to judge. Take it slower for a grade."
            case nil: notes.count < Self.enoughNotes
                ? "Sing for at least a minute and I can tell you more."
                : "Only \(heard) of \(notes.count) notes came through clearly. Sit closer to the Mac, or turn the sitar down."
            }
            return
        }

        // Arrivals. A note that settled on another swar was not reached at all.
        let reached = sung.compactMap { s in s.arrival.map { Reach(note: s.note, arrival: $0) } }
        let arrivals = reached + missed.map { Reach(note: $0.note, arrival: .init(score: 0, fault: .search, late: 0)) }
        let arrivalScore = mean(arrivals.map(\.arrival.score))
        let moves = Dictionary(grouping: arrivals, by: { [$0.note.previous ?? -99, $0.note.swar] }).values.map { group -> Move in
            let faults = Dictionary(grouping: group.compactMap(\.arrival.fault), by: { $0 }).mapValues(\.count)
            let worst = faults.max { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }
            return Move(from: group[0].note.previous, to: group[0].note.swar, count: group.count,
                        score: Int(mean(group.map(\.arrival.score)).rounded()), fault: worst?.key, faulty: worst?.value ?? 0)
        }
        let weak = moves.filter { $0.score < 72 && $0.faulty >= 2 && $0.count >= 3 }
            .sorted { ($0.weight, $0.id) > ($1.weight, $1.id) }
        weakMoves = Array(weak.prefix(4))

        // Holds.
        let holds = sung.compactMap(\.hold)
        let holdScore = holds.count >= 12 ? mean(holds.map(\.score)) : nil

        // Where each swar lands, time after time.
        swaras = Dictionary(grouping: sung, by: \.note.swar).filter { $0.value.count >= 4 }.map { swar, group in
            let centres = group.map(\.centre), middle = median(centres)
            let spread = 1.25 * mean(centres.map { abs($0 - middle) })
            let off = InTune.distance(middle, from: swar)
            let score = 0.65 * Scale.score(spread, best: 8, worst: 40) + 0.35 * Scale.score(abs(off), best: 8, worst: 50)
            return Swar(swar: swar, count: group.count, off: off, spread: spread, score: Int(score.rounded()))
        }.sorted { $0.swar < $1.swar }
        let landings = swaras.reduce(0) { $0 + $1.count }
        let points = swaras.reduce(0) { $0 + $1.score * $1.count }
        let consistencyScore: Double? = landings >= 12 ? Double(points) / Double(landings) : nil

        // The arrival matters most in this practice.
        var total = arrivalScore * 0.45, weight = 0.45
        if let holdScore { (total, weight) = (total + holdScore * 0.30, weight + 0.30) }
        if let consistencyScore { (total, weight) = (total + consistencyScore * 0.25, weight + 0.25) }
        let score = Int((total / weight).rounded())
        self.score = score

        arrival = Aspect(score: Int(arrivalScore.rounded()), remark: Self.remark(arrivals: arrivals.map(\.arrival)))
        hold = Aspect(score: holdScore.map { Int($0.rounded()) }, remark: Self.remark(holds: holds))
        let landing = Self.remark(swaras: swaras)
        consistency = Aspect(score: consistencyScore.map { Int($0.rounded()) }, remark: landing.prefix(1).uppercased() + landing.dropFirst())

        // A faster tempo has to be earned at this one, on the arrivals above all.
        let here = notes.filter { Int($0.bpm.rounded()) == bpm }
        let judgedHere = here.filter { if case .unheard = $0.outcome { false } else { true } }.count
        let faster = bpm + Self.tempoStep
        let earned = score >= 78 && arrivalScore >= 75 && judgedHere >= Self.enoughForTempo && judgedHere * 10 >= here.count * 6
        suggestedBPM = earned && 60 / Double(faster) >= NoteJudge.shortestNote ? faster : nil

        headline = Self.headline(score: score, arrival: arrivalScore, hold: holdScore, consistency: consistencyScore, weak: weak)
        good = Self.praise(moves: moves, swaras: swaras, holds: sung, arrivals: arrivals)
        next = Self.advice(score: score, bpm: bpm, weak: weak, swaras: swaras, holds: holds, holdScore: holdScore, arrivals: arrivals)
        caveat = heard * 10 < notes.count * 9
            ? "Graded on \(heard) of \(notes.count) notes. The rest were too quiet, too short or too unclear to judge, and don't count against you."
            : nil
    }

    private struct Reach {
        let note: SungNote
        let arrival: JudgedNote.Arrival
    }

    private struct Sung {
        let note: SungNote
        let bpm: Double
        let centre: Double
        let arrival: JudgedNote.Arrival?
        let hold: JudgedNote.Hold?
    }

    // MARK: - Words

    private static func headline(score: Int, arrival: Double, hold: Double?, consistency: Double?, weak: [Move]) -> String {
        var parts: [(String, Double)] = [("arrivals", arrival)]
        if let hold { parts.append(("holding", hold)) }
        if let consistency { parts.append(("consistency", consistency)) }
        let best = parts.max { $0.1 < $1.1 }!, worst = parts.min { $0.1 < $1.1 }!
        if worst.1 >= 78 {
            if let move = weak.first { return "Well sung. The first thing to fix is how you reach \(SwarName.of(move.to))." }
            return worst.1 >= 88 ? "A clean session. You went straight to the swaras and stayed on them."
                : "A good session. Your swaras were mostly direct, steady and in place."
        }
        let work = switch worst.0 {
        case "arrivals": "The work is in the arrivals: hear the swar first, then go straight to it."
        case "holding": "The work is in the holding: once you are there, stay completely still."
        default: "The work is in the landing: each swar has to come to the same place each time."
        }
        return best.1 >= 78 ? "Your \(best.0) \(best.0 == "arrivals" ? "were" : "was") good. \(work)" : work
    }

    private static func remark(arrivals: [JudgedNote.Arrival]) -> String {
        let direct = arrivals.filter { $0.fault == nil }.count
        let share = "\(percent(direct, arrivals.count)) of notes reached directly"
        let faults = Dictionary(grouping: arrivals.compactMap(\.fault), by: { $0 }).mapValues(\.count)
        guard let (fault, count) = faults.max(by: { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }),
              count * 20 >= arrivals.count else { return share + "." }
        let habit = switch fault {
        case .slide: "you stop short and slide in"
        case .overshoot: "you go past and come back"
        case .search: "you look for the note before settling"
        }
        return "\(share). When not, \(habit) most often."
    }

    private static func remark(holds: [JudgedNote.Hold]) -> String {
        guard holds.count >= 12 else { return "The notes were too short to judge this." }
        let wobble = median(holds.map(\.wobble)), drift = median(holds.map(\.drift))
        let sinking = holds.filter { $0.drift < -25 }.count, rising = holds.filter { $0.drift > 25 }.count
        if max(sinking, rising) * 4 >= holds.count, abs(drift) > 10 {
            return sinking > rising ? "Notes tend to sink before they end." : "Notes tend to creep up before they end."
        }
        if wobble <= 14 { return "Still from start to end." }
        return wobble <= 25 ? "Mostly steady, with a slight waver." : "The pitch wavers while you hold it."
    }

    private static func remark(swaras: [Swar]) -> String {
        guard let worst = swaras.min(by: { $0.score < $1.score }) else { return "Not enough repeats to judge this." }
        if let tilted = swaras.filter({ abs($0.off) >= 20 }).max(by: { abs($0.off) < abs($1.off) }) {
            return "\(SwarName.of(tilted.swar)) sits \(tilted.off < 0 ? "low" : "high")."
        }
        return worst.score >= 78 ? "Every swar came back to the same place." : "\(SwarName.of(worst.swar)) moves around the most."
    }

    private static func praise(moves: [Move], swaras: [Swar], holds: [Sung], arrivals: [Reach]) -> [String] {
        var good: [String] = []
        // The widest clean move is the one to be proud of.
        let clean = moves.filter { $0.count >= 4 && $0.score >= 85 && $0.from != nil }
        if let best = clean.max(by: { ($0.width, $0.score, $0.id) < ($1.width, $1.score, $1.id) }) {
            good.append("\(best.name) was clean: \(best.count - best.faulty) of \(best.count) went straight there.")
        }
        if let best = swaras.filter({ $0.score >= 80 }).max(by: { ($0.score, $0.count, $0.swar) < ($1.score, $1.count, $1.swar) }) {
            good.append("\(SwarName.of(best.swar)) was your most dependable swar.")
        }
        let steady: [(Int, Double)] = Dictionary(grouping: holds, by: \.note.swar).compactMap { swar, group in
            let scores = group.compactMap { $0.hold?.score }
            return scores.count >= 4 ? (swar, mean(scores)) : nil
        }
        if let best = steady.max(by: { ($0.1, $0.0) < ($1.1, $1.0) }), best.1 >= 80 {
            good.append("You held \(SwarName.of(best.0)) the stillest.")
        }
        let swar = arrivals.filter { $0.note.voice == .swar }.map(\.arrival.score)
        let aakar = arrivals.filter { $0.note.voice == .aakar }.map(\.arrival.score)
        if min(swar.count, aakar.count) >= 20, mean(aakar) >= mean(swar) - 3, mean(aakar) >= 75 {
            good.append("Your aakar was as clean as your swar, which is the harder of the two.")
        }
        return good.prefix(3).map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    private static func advice(score: Int, bpm: Int, weak: [Move], swaras: [Swar], holds: [JudgedNote.Hold], holdScore: Double?,
                               arrivals: [Reach]) -> [String] {
        var next: [String] = []
        if let move = weak.first {
            let to = SwarName.of(move.to)
            let cure = switch move.fault! {
            case .slide: "Hear \(to) in your head before you leave, then place it. Leave a tiny silence before it until it lands, then join the two."
            case .overshoot: "Sing it softly and aim smaller, so that you land on \(to) and not above or beyond it."
            case .search: "Stop on \(to) for four beats against the tanpura, then come back to the move at half speed."
            }
            let place = drill(for: move).map { " Alankar \($0 + 1) is good practice for it." } ?? ""
            next.append("\(move.name): \(cure)\(place)")
        }
        if let swar = swaras.filter({ $0.score < 72 || abs($0.off) >= 20 }).min(by: { $0.score < $1.score }) {
            let name = SwarName.of(swar.swar)
            let where_ = abs(swar.off) >= 8 ? "It sits \(swar.off < 0 ? "low" : "high")." : "It lands in a different place each time."
            next.append("\(name): \(where_) Hold it for eight slow beats against the tanpura before you start, five times.")
        }
        if let holdScore, holdScore < 72 {
            let sinking = median(holds.map(\.drift)) < -10
            next.append(sinking ? "Holding: keep the breath moving to the very end of the note. It sinks when the breath gives out."
                                : "Holding: sing one long Sa and one long Pa on a single even breath each, as softly as you can keep steady.")
        }
        let swar = arrivals.filter { $0.note.voice == .swar }.map(\.arrival.score)
        let aakar = arrivals.filter { $0.note.voice == .aakar }.map(\.arrival.score)
        if min(swar.count, aakar.count) >= 20, mean(swar) - mean(aakar) >= 10 {
            next.append("Aakar: your arrivals loosen without the names. Sing the phrase in swar, then at once in aakar, thinking the names.")
        }
        if score < 55, bpm > 50 { next.insert("Take the next session at \(max(40, bpm - 10)) BPM. Clean and slow comes before fast.", at: 0) }
        if next.isEmpty { next.append("Keep these alankars as they are, and listen for each swar before you sing it.") }
        return next.prefix(3).map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    /// The alankar that is made of this move more than any other.
    private static func drill(for move: Move) -> Int? {
        guard let from = move.from else { return nil }
        let shares: [(alankar: Int, share: Double)] = Dictionary(grouping: AlankarSession.notes, by: \.alankar).map { alankar, notes in
            let uses = notes.filter { $0.previous == from && $0.swar == move.to }.count
            return (alankar, Double(uses) / Double(notes.count))
        }
        return shares.filter { $0.share > 0 }.max { ($0.share, -$0.alankar) < ($1.share, -$1.alankar) }?.alankar
    }

    private static func percent(_ part: Int, _ whole: Int) -> String {
        "\(whole == 0 ? 0 : Int((Double(part) / Double(whole) * 100).rounded()))%"
    }
}

private extension Breakdown.Move {
    /// A weakness met often matters more than one met three times.
    var width: Int { abs(to - (from ?? to)) }
    var weight: Double { Double(100 - score) * Double(count).squareRoot() }
}

/// The sitar is tuned in equal steps, the tanpura's overtones ask for slightly different ones, and a trained ear
/// may follow either. Both are in tune, and so is anything between them.
private enum InTune {
    private static let ranges: [Int: ClosedRange<Double>] = [
        0: 0...0, 2: 0...4, 4: -14...0, 5: -2...0, 7: 0...2, 9: -16...6, 11: -12...0,
    ]

    static func distance(_ cents: Double, from swar: Int) -> Double {
        let range = ranges[((swar % 12) + 12) % 12] ?? 0...0
        return cents < range.lowerBound ? cents - range.lowerBound : cents > range.upperBound ? cents - range.upperBound : 0
    }
}

private func mean(_ values: [Double]) -> Double {
    values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
}
