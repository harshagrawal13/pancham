import SwiftUI

/// A voice held against the tanpura: which swara it is, and how true it sits.
struct VoiceView: View {
    @Bindable var tuner: TunerEngine

    var body: some View {
        ScrollView {
            VStack(spacing: Device.isPhone ? 20 : 26) {
                VStack(spacing: 10) {
                    SungSwara(live: tuner.live)
                    CentsTrail(live: tuner.live)
                }
                help
                VStack(spacing: 10) {
                    if Device.isPhone {
                        Ladder(tuner: tuner, range: 0...12)
                        Ladder(tuner: tuner, range: -12...(-1))
                    } else {
                        Ladder(tuner: tuner, range: -12...12)
                    }
                    TargetHold(tuner: tuner)
                }
                Columns(alignment: .center, spacing: 32, phoneAlignment: .center, phoneSpacing: 16) {
                    if !Device.isPhone { FirstStringChoice(tuner: tuner) }
                    if tuner.isListening {
                        SolidButton(tuner.sessionActive ? "Finish" : "Score my singing") {
                            tuner.sessionActive ? tuner.endSession() : tuner.startSession()
                        }
                    }
                }
                if let summary = tuner.lastSummary { VoiceSummary(summary: summary) }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, Device.isPhone ? 12 : 28)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private var help: some View {
        if let error = tuner.audioError {
            Text(error).font(Theme.ui(.body)).foregroundStyle(Theme.accent)
        } else if tuner.micPermission == .denied {
            Text("The microphone is off for Pancham. Turn it on in \(Device.settings), under Privacy & Security, to see your voice here.")
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.accent)
        } else {
            Text("Press play for the tanpura, then hold a note. Headphones keep the tanpura out of the microphone.")
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.soft)
        }
    }
}

/// Apart from the rest of the page, because it changes twenty times a second.
private struct SungSwara: View {
    let live: TunerTelemetry

    var body: some View {
        let swara = live.nearestSemitone.map(Swara.init(semitone:))
        VStack(spacing: 4) {
            SwaraView(token: (swara ?? Swara(semitone: 0)).token, fontSize: 104,
                      color: swara == nil ? Theme.line : live.onTarget ? Theme.good : Theme.ink)
                .frame(height: Device.isPhone ? 150 : 176)
            Text(reading)
                .font(Theme.ui(.body))
                .monospacedDigit()
                .foregroundStyle(live.onTarget ? Theme.good : Theme.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(swara.map { "\($0.roman), \(reading)" } ?? reading)
    }

    private var reading: String {
        guard let hz = live.pitchHz else { return "Hold a note" }
        let cents = Int(abs(live.cents).rounded())
        let place = Double(cents) <= TunerEngine.inTuneThresholdCents ? "In tune" : "\(cents) cents \(live.cents < 0 ? "low" : "high")"
        return "\(place), \(Int(hz.rounded())) Hz"
    }
}

/// The last few seconds of the voice around the middle of its swara.
private struct CentsTrail: View {
    let live: TunerTelemetry

    /// Nil where nothing was sung.
    @State private var trail: [Double?] = []
    private let clock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            context.fill(Path(CGRect(x: 0, y: middle - 0.75, width: size.width, height: 1.5)), with: .color(Theme.line))
            let place = { (index: Int, cents: Double) in
                CGPoint(x: size.width * 0.72 - CGFloat(trail.count - 1 - index) * 4, y: middle - cents / 50 * (middle - 12))
            }
            var path = Path(), last: Double?
            for (index, cents) in trail.enumerated() {
                if let cents {
                    // A jump of more than half a swara is a new note, not a slide.
                    if let last, abs(cents - last) <= 60 { path.addLine(to: place(index, cents)) } else { path.move(to: place(index, cents)) }
                }
                last = cents
            }
            context.stroke(path, with: .color(Theme.soft), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let cents = trail.last ?? nil {
                let center = place(trail.count - 1, cents)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)), with: .color(Theme.accent))
            }
        }
        .frame(height: Device.isPhone ? 60 : 110)
        .accessibilityHidden(true)
        .onReceive(clock) { _ in
            let cents = live.pitchHz == nil ? nil : live.cents
            guard cents != nil || trail.contains(where: { $0 != nil }) else { return }      // nothing to draw
            trail.append(cents)
            if trail.count > 180 { trail.removeFirst() }
        }
    }
}

/// The swaras of a range, up to all from mandra Sa to taar Sa. Clicking one makes it the one to hold.
private struct Ladder: View {
    let tuner: TunerEngine
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Swara.allRungs.reversed().filter { range.contains($0.semitone) }) { swara in
                let isTarget = tuner.targetSemitone == swara.semitone
                Button { tuner.targetSemitone = isTarget ? nil : swara.semitone } label: {
                    SwaraView(token: swara.token, fontSize: 16, color: isTarget ? Theme.accent : swara.pitchClass == 0 ? Theme.ink : Theme.soft)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(isTarget ? Theme.disc.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hold \(swara.roman)")
                .accessibilityLabel(swara.roman)
                .accessibilityAddTraits(isTarget ? .isSelected : [])
            }
        }
        .overlay(alignment: .bottomLeading) { LadderMark(live: tuner.live, range: range) }
    }
}

private struct LadderMark: View {
    let live: TunerTelemetry
    let range: ClosedRange<Int>

    var body: some View {
        GeometryReader { geo in
            let low = Double(range.lowerBound) - 0.5
            if let pitch = live.midiFloat, (low...(Double(range.upperBound) + 0.5)).contains(pitch) {
                Circle()
                    .fill(live.onTarget ? Theme.good : Theme.accent)
                    .frame(width: 7, height: 7)
                    .position(x: (pitch - low) / Double(range.count) * geo.size.width, y: geo.size.height)
                    .animation(.linear(duration: 0.045), value: pitch)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TargetHold: View {
    let tuner: TunerEngine

    var body: some View {
        if let target = tuner.targetSemitone {
            let held = tuner.live.holdSeconds
            Text(held >= TunerEngine.targetHoldGoal
                 ? "Held \(Swara(semitone: target).roman) for \(Int(held)) seconds"
                 : "Hold \(Swara(semitone: target).roman) in tune for \(Int(TunerEngine.targetHoldGoal)) seconds: \(held.formatted(.number.precision(.fractionLength(1))))")
                .font(Theme.ui(.body))
                .monospacedDigit()
                .foregroundStyle(held >= TunerEngine.targetHoldGoal ? Theme.good : Theme.soft)
        } else {
            Text("Choose a swara to hold it against the clock").font(Theme.ui(.body)).foregroundStyle(Theme.soft)
        }
    }
}

private struct VoiceSummary: View {
    let summary: RiyazSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("\(summary.score)%").font(Theme.serif(.title)).foregroundStyle(Theme.accent)
                Text("in tune, over \(time(summary.voicedSeconds)) of singing").font(Theme.ui(.body)).foregroundStyle(Theme.ink)
            }
            Text(summary.feedback).font(Theme.ui(.body)).foregroundStyle(Theme.ink)
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                ForEach(summary.stats) { stat in
                    GridRow {
                        Text(stat.swara.roman).foregroundStyle(Theme.ink)
                        Text("\(Int((stat.accuracy * 100).rounded()))% in tune")
                            .foregroundStyle(summary.needsWork.contains { $0.id == stat.id } ? Theme.accent : Theme.ink)
                        if !Device.isPhone { Text("sung for \(time(stat.sungSeconds))").foregroundStyle(Theme.soft) }
                        Text("\(Device.isPhone ? "held" : "longest hold") \(time(stat.bestHold))").foregroundStyle(Theme.soft)
                    }
                }
            }
            .font(Theme.ui(.body))
            .monospacedDigit()
        }
        .padding(.top, 12)
    }

    private func time(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s"
    }
}

private extension Swara {
    var token: SwaraToken {
        SwaraToken(id: semitone, glyph: glyph, isKomal: isKomal, isTivra: isTivra, isMandra: isMandra, isTaar: isTaar, isSustain: false)
    }
}
