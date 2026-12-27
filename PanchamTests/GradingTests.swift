import XCTest

/// Grades pretend singers whose faults are known.
final class GradingTests: XCTestCase {
    private static let sa = 60
    private static let matra = 0.75

    /// How a pretend singer sings. Pitches are in cents.
    private struct Singer {
        var lag = 0.1
        /// Seconds from one note to the next.
        var glide = 0.08
        /// How far short each note is reached, and how long the rest of the way takes.
        var short: (SungNote) -> Double = { _ in 0 }
        var creep = 0.25
        var past: (SungNote) -> Double = { _ in 0 }
        var off: (SungNote, Int) -> Double = { _, _ in 0 }
        var wobble = 0.0
        var sink = 0.0
        var octave = 0

        func pitch(_ note: SungNote, _ number: Int, from: Double?, at t: Double) -> Double {
            let target = Double(GradingTests.sa + note.swar + octave) + off(note, number) / 100
            let direction = (note.previous ?? note.swar - 1) <= note.swar ? 1.0 : -1.0
            let first = target - direction * short(note) / 100
            var pitch = first
            if let from, t < glide { pitch = from + (first - from) * (0.5 - 0.5 * cos(.pi * t / glide)) }
            let since = t - (from == nil ? 0 : glide)
            if since > 0 { pitch = target - direction * short(note) / 100 * max(0, 1 - since / creep) }
            pitch += direction * past(note) / 100 * exp(-pow((t - glide - 0.05) / 0.05, 2))
            return pitch + wobble / 100 * sin(2 * .pi * 4 * t) - sink / 100 * t / (Double(note.matras) * GradingTests.matra)
        }
    }

    private static func notes(_ matras: Range<Int>) -> [SungNote] {
        AlankarSession.notes.filter { matras.contains($0.start) }
    }

    /// The pitch a singer makes every hundredth of a second.
    private static func line(_ singer: Singer, _ matras: Range<Int>) -> [Double?] {
        var line = [Double?](repeating: nil, count: Int(Double(matras.count) * matra / PitchTrack.step) + 100)
        var last: Double?
        for (number, note) in notes(matras).enumerated() {
            if note.previous == nil { last = nil }
            let start = Double(note.start - matras.lowerBound) * matra + singer.lag
            for t in Int(start / PitchTrack.step)..<Int((start + Double(note.matras) * matra) / PitchTrack.step) {
                line[t] = singer.pitch(note, number, from: last, at: Double(t) * PitchTrack.step - start)
            }
            last = singer.pitch(note, number, from: nil, at: Double(note.matras) * matra)
        }
        return line
    }

    private static func stretch(_ matras: Range<Int>, bpm: Double = 80) -> PlayedStretch {
        PlayedStretch(origin: -Double(matras.lowerBound) * matra, bpm: bpm, matras: matras)
    }

    /// Alankars 2 to 4, in swar and aakar.
    private static let part: Range<Int> = {
        let passes = AlankarSession.passes
        return passes[AlankarSession.firstPass(of: 1)].start..<passes[AlankarSession.firstPass(of: 4)].start
    }()

    private func grade(_ singer: Singer) -> Breakdown {
        Breakdown(NoteJudge.judge(PitchTrack(pitches: Self.line(singer, Self.part)), sa: Self.sa, stretch: Self.stretch(Self.part)))
    }

    // MARK: - Arrivals

    func testADirectSingerGetsAnExcellentGradeAndIsOfferedAFasterTempo() throws {
        for singer in [Singer(), Singer(lag: 0.3), Singer(lag: 0, octave: -12), Singer(glide: 0.12)] {
            let breakdown = grade(singer)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(breakdown.score), 95)
            XCTAssertTrue(breakdown.weakMoves.isEmpty)
            XCTAssertNil(breakdown.caveat)
            XCTAssertEqual(breakdown.bpm, 80)
            XCTAssertEqual(breakdown.suggestedBPM, 85)
        }
    }

    func testSlidingIntoNotesCostsMarksEvenWhenTheyEndInTune() throws {
        let breakdown = grade(Singer(short: { _ in 130 }))
        XCTAssertLessThan(try XCTUnwrap(breakdown.arrival.score), 65)
        XCTAssertGreaterThan(try XCTUnwrap(breakdown.consistency.score), 90)
        XCTAssertTrue(breakdown.weakMoves.allSatisfy { $0.fault == .slide })
        XCTAssertNil(breakdown.suggestedBPM)
    }

    func testAFaultInOneSwarIsNamed() throws {
        let slides = grade(Singer(short: { $0.swar == 7 ? 150 : 0 }))
        XCTAssertFalse(slides.weakMoves.isEmpty)
        XCTAssertTrue(slides.weakMoves.allSatisfy { $0.to == 7 && $0.fault == .slide })
        XCTAssertTrue(try XCTUnwrap(slides.next.first).contains("Pa"))

        let overshoots = grade(Singer(past: { $0.swar == 4 ? 160 : 0 }))
        XCTAssertFalse(overshoots.weakMoves.isEmpty)
        XCTAssertTrue(overshoots.weakMoves.allSatisfy { $0.to == 4 && $0.fault == .overshoot })
    }

    // MARK: - Holding and consistency

    func testAWaveringOrSinkingVoiceIsMarkedOnHoldingNotOnArrivals() throws {
        let wavering = grade(Singer(wobble: 45))
        XCTAssertLessThan(try XCTUnwrap(wavering.hold.score), 65)
        XCTAssertGreaterThan(try XCTUnwrap(wavering.arrival.score), 80)
        let sinking = grade(Singer(sink: 70))
        XCTAssertLessThan(try XCTUnwrap(sinking.hold.score), 70)
        XCTAssertEqual(sinking.hold.remark, "Notes tend to sink before they end.")
    }

    func testASwarThatLandsInDifferentPlacesIsInconsistent() throws {
        let breakdown = grade(Singer(off: { $0.swar == 9 ? [-50, 0, 50][$1 % 3] : 0 }))
        let worst = try XCTUnwrap(breakdown.swaras.min { $0.score < $1.score })
        XCTAssertEqual(worst.swar, 9)
        XCTAssertLessThan(worst.score, 60)
        XCTAssertTrue(breakdown.next.contains { $0.hasPrefix("Dha") })
    }

    func testTheTanpurasGaIsAsMuchInTuneAsTheSitars() throws {
        func ga(_ off: Double) throws -> Breakdown.Swar {
            try XCTUnwrap(grade(Singer(off: { note, _ in note.swar == 4 ? off : 0 })).swaras.first { $0.swar == 4 })
        }
        XCTAssertEqual(try ga(0).off, 0, accuracy: 1)
        XCTAssertEqual(try ga(-14).off, 0, accuracy: 1)
        XCTAssertEqual(try ga(-44).off, -30, accuracy: 2)
    }

    // MARK: - What can't be judged

    func testNotesThatWereNotHeardDoNotCountAgainstTheSinger() throws {
        var line = Self.line(Singer(), Self.part)
        for t in line.indices where t % 300 < 110 { line[t] = nil }
        let breakdown = Breakdown(NoteJudge.judge(PitchTrack(pitches: line), sa: Self.sa, stretch: Self.stretch(Self.part)))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(breakdown.score), 90)
        XCTAssertNotNil(breakdown.caveat)
    }

    func testSilenceGetsNoGrade() {
        let silence = PitchTrack(pitches: Array(repeating: nil, count: 60_000))
        let judged = NoteJudge.judge(silence, sa: Self.sa, stretch: Self.stretch(Self.part))
        XCTAssertNil(Breakdown(judged).score)
        XCTAssertNil(Breakdown(judged).suggestedBPM)
        XCTAssertTrue(Breakdown([], trouble: .notAllowed).caveat!.contains("System Settings"))
    }

    /// The live marks judge a recording that ends anywhere, also just before a note that is sung twice.
    func testARecordingMayEndAtAnyMoment() throws {
        let passes = AlankarSession.passes
        let start = try XCTUnwrap(passes[AlankarSession.firstPass(of: 9)...].first).start
        let part = start..<(start + 14)
        XCTAssertTrue(Self.notes(part).contains { $0.previous == $0.swar })
        // Late enough that the note's own moment is still to come when the recording ends.
        let line = Self.line(Singer(lag: 0.3), part)
        for end in stride(from: 250, to: line.count, by: 3) {
            let matras = start..<(start + min(14, Int(Double(end) * PitchTrack.step / Self.matra) + 1))
            let judged = NoteJudge.judge(PitchTrack(pitches: Array(line[..<end])), sa: Self.sa, stretch: Self.stretch(matras),
                                         until: Double(end) * PitchTrack.step)
            XCTAssertFalse(judged.isEmpty)
        }
    }

    func testAShortSessionIsGradedButEarnsNoFasterTempo() throws {
        let start = Self.part.lowerBound
        let part = start..<(start + 40)
        let breakdown = Breakdown(NoteJudge.judge(PitchTrack(pitches: Self.line(Singer(), part)), sa: Self.sa, stretch: Self.stretch(part)))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(breakdown.score), 90)
        XCTAssertNil(breakdown.suggestedBPM)
    }

    func testABreakdownSurvivesBeingStored() throws {
        let breakdown = grade(Singer(short: { $0.swar == 7 ? 150 : 0 }))
        XCTAssertEqual(try JSONDecoder().decode(Breakdown.self, from: JSONEncoder().encode(breakdown)), breakdown)
    }

    // MARK: - From sound

    /// Alankar 11, whose wide jumps are the easiest to tell apart, with the app playing the same notes through a
    /// speaker as loudly as the singer. The two clocks run at slightly different speeds.
    func testTheSingerIsHeardThroughTheAppsOwnSound() throws {
        let start = AlankarSession.passes[AlankarSession.firstPass(of: 10)].start, matras = start..<(start + 64)
        let notes = Self.notes(matras), count = Int(Double(matras.count) * Self.matra * 16_000)
        func tone(_ midi: (Double) -> Double?, _ shape: [Float], decay: Double = 0) -> [Float] {
            var phase = 0.0, age = 0.0, before: Double?
            return (0..<count).map { i in
                guard let pitch = midi(Double(i) / 16_000) else { before = nil; return 0 }
                if before == nil || abs(before! - pitch) > 0.5 { age = 0 }
                before = pitch
                age += 1 / 16_000.0
                phase += 440 * pow(2, (pitch - 69) / 12) / 16_000
                var sum: Float = 0
                for (h, level) in shape.enumerated() { sum += level * Float(sin(2 * .pi * phase * Double(h + 1))) }
                return sum * 0.1 * Float(exp(-age * decay))
            }
        }
        let played = tone({ t in
            let at = start + Int(t / Self.matra)
            return notes.first { $0.start <= at && at < $0.start + $0.matras }.map { Double(Self.sa + $0.swar) }
        }, [1, 0.8, 0.6, 0.5, 0.4, 0.3], decay: 2).enumerated().map { i, sample -> Float in
            // The drum on every beat.
            let since = (Double(i) / 16_000).truncatingRemainder(dividingBy: Self.matra)
            return sample + Float.random(in: -0.2...0.2) * Float(exp(-since * 40))
        }
        // Nobody holds a note so still that it stays in step with a string.
        let line = Self.line(Singer(short: { $0.swar == 7 ? 200 : 0 }, off: { [-14, 9, -4, 15, 3][$1 % 5] }, wobble: 8), matras)
        let voice = tone({ line[Int($0 / PitchTrack.step)] }, [0.6, 1, 0.7, 0.3, 0.2])
        let nobody = [Float](repeating: 0, count: count)

        func recorded(_ voice: [Float]) -> RecordedStretch {
            // The speaker's delay, and a wall that sends the sound back.
            let heard = (0..<count).map { i -> Float in
                let direct: Float = i >= 900 ? played[i - 900] : 0
                let echo: Float = i >= 1500 ? 0.4 * played[i - 1500] : 0
                return voice[i] + direct + echo + Float.random(in: -0.0005...0.0005)
            }
            func timed(_ sound: [Float], rate: Double) -> TimedSound {
                var out = TimedSound()
                sound.withUnsafeBufferPointer { all in
                    for from in stride(from: 0, to: count - 512, by: 512) {
                        out.add(UnsafeBufferPointer(rebasing: all[from..<(from + 512)]), at: 100 + Double(from) / rate)
                    }
                }
                return out
            }
            let stretch = PlayedStretch(origin: 100 - Double(start) * Self.matra, bpm: 80, matras: matras)
            return RecordedStretch(played: stretch, voice: timed(heard, rate: 16_000), sound: timed(played, rate: 16_000))
        }
        func judged(_ voice: [Float]) -> [JudgedNote] { SessionRecording([recorded(voice)]).judge(sa: Self.sa) }
        let sung = judged(voice)
        let slides = sung.filter {
            if case .sung(_, let arrival?, _) = $0.outcome { arrival.fault == .slide } else { false }
        }
        XCTAssertGreaterThanOrEqual(sung.filter { if case .sung = $0.outcome { true } else { false } }.count, sung.count * 8 / 10)
        XCTAssertFalse(slides.isEmpty)
        XCTAssertTrue(slides.allSatisfy { $0.note.swar == 7 })

        let alone = judged(nobody)
        XCTAssertTrue(alone.allSatisfy { if case .unheard = $0.outcome { true } else { false } }, "the sitar must never be graded")

        /// The marks as they build up, from no more than had been recorded by then: looks taken while a note is still
        /// being sung.
        func live(_ voice: [Float], every step: Int = 1) -> (marks: LiveMarks, everShown: Set<Int>) {
            let whole = recorded(voice)
            var judge = LiveJudge(), marks = LiveMarks(), shown: Set<Int> = []
            marks.begin(at: start)
            for end in stride(from: start + 3, to: matras.upperBound, by: step) {
                let now = 100 + (Double(end - start) + 0.7) * Self.matra
                let recent = RecordedStretch(played: PlayedStretch(origin: whole.played.origin, bpm: 80, matras: start..<end),
                                             voice: whole.voice.part(until: now), sound: whole.sound.part(until: now))
                marks.add(judge.listen(to: recent, until: now, sa: Self.sa) ?? [])
                shown.formUnion(notes.map(\.start).filter { marks[$0] != nil })
            }
            return (marks, shown)
        }
        let flatPa = Self.line(Singer(off: { note, _ in note.swar == 7 ? -55 : 0 }, wobble: 8), matras)
        let (marks, _) = live(tone({ flatPa[Int($0 / PitchTrack.step)] }, [0.6, 1, 0.7, 0.3, 0.2]), every: 2)
        let shown = notes.compactMap { note in marks[note.start].map { (note.swar, $0) } }
        XCTAssertGreaterThanOrEqual(shown.count, notes.count * 7 / 10)
        XCTAssertTrue(marks.isHearing)
        let pa = shown.filter { $0.0 == 7 }, others = shown.filter { $0.0 != 7 }
        XCTAssertGreaterThanOrEqual(pa.filter { $0.1 == .low }.count * 10, pa.count * 8)
        XCTAssertGreaterThanOrEqual(others.filter { $0.1 == .inTune }.count * 10, others.count * 9)

        let (silent, everShown) = live(nobody)
        XCTAssertTrue(everShown.isEmpty, "the sitar must never turn a note green")
        XCTAssertTrue(silent.isDeaf)
    }

    func testMarksOfAPhraseSungAgainStartAfresh() throws {
        let start = Self.part.lowerBound, part = start..<(start + 14)
        let judged = NoteJudge.judge(PitchTrack(pitches: Self.line(Singer(), part)), sa: Self.sa, stretch: Self.stretch(part))
        var marks = LiveMarks()
        marks.begin(at: start)
        marks.add(judged.map { .init(start: $0.note.start, mark: LiveMark($0), isOver: true) })
        XCTAssertEqual(marks[start + 2], .inTune)
        XCTAssertEqual(marks[start + 6], .inTune)
        marks.begin(at: start + 4)
        XCTAssertEqual(marks[start + 2], .inTune)
        XCTAssertNil(marks[start + 6])
        XCTAssertFalse(marks.isDeaf)
    }

    func testTwoClocksAreBroughtTogether() {
        let rate = 16_000 * (1 + 80e-6)         // a device that runs a little fast
        let tone = (0..<(16_000 * 30)).map { Float(sin(2 * .pi * 200 * Double($0) / rate)) }
        var sound = TimedSound()
        tone.withUnsafeBufferPointer { all in
            for from in stride(from: 0, to: tone.count, by: 480) {
                sound.add(UnsafeBufferPointer(rebasing: all[from..<(from + 480)]), at: 50 + Double(from) / rate + Double(from % 7) * 1e-6)
            }
        }
        let aligned = sound.aligned(from: 51, count: 16_000 * 28)
        for i in stride(from: 100, to: aligned.count, by: 4_321) {
            XCTAssertEqual(aligned[i], Float(sin(2 * .pi * 200 * (1 + Double(i) / 16_000))), accuracy: 0.03)
        }
    }
}

private extension TimedSound {
    /// The last seconds of what had been recorded by `time`.
    func part(until time: Double) -> TimedSound {
        var out = TimedSound()
        let from = max(100, time - LiveJudge.window - 0.5)
        let samples = aligned(from: from, count: Int((time - from) * EchoCanceller.sampleRate))
        samples.withUnsafeBufferPointer { out.add($0, at: from) }
        return out
    }
}
