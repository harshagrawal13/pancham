import SwiftUI

/// The tuner half of the riyaz screen: a 60fps vocal pitch tuner over the tanpura, whose controls are in the bar
/// below. The 25-rung ladder never re-renders on 20 Hz pitch updates.
struct TanpuraView: View {
    let tuner: TunerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StageTitle(title: "Tanpura and tuner",
                       detail: "Hold a note to see how close it is. Headphones keep the tanpura out of the microphone.")

            if let error = tuner.audioError {
                AudioErrorBanner(message: error)
            }
            if tuner.micPermission == .denied {
                micDeniedBanner
            }

            HStack(alignment: .top, spacing: 24) {
                ladderPanel
                    .frame(minWidth: 280, maxWidth: 360)

                VStack(alignment: .leading, spacing: 18) {
                    LivePitchReadoutCard(live: tuner.live, targetSemitone: tuner.targetSemitone)
                    if let summary = tuner.lastSummary {
                        RiyazSummaryCard(summary: summary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .onAppear {
            tuner.begin()
        }
        .onDisappear {
            tuner.end()
        }
    }

    private var micDeniedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "mic.slash.fill").foregroundStyle(Theme.danger)
            Text("Microphone access is denied. Enable Pancham in System Settings → Privacy & Security → Microphone to see live pitch.")
                .font(Theme.ui(12))
                .foregroundStyle(Theme.ink)
            Spacer()
        }
        .padding(12)
        .background(Theme.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Ladder Panel (Static Rungs + Isolated Live Pitch Line)

    private var ladderPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("SWARA LADDER")
                    .font(Theme.ui(10, weight: .medium))
                    .tracking(2.0)
                    .foregroundStyle(Theme.muted)
                Spacer()
                if tuner.targetSemitone != nil {
                    Button("Clear target") {
                        tuner.targetSemitone = nil
                    }
                    .buttonStyle(.plain)
                    .font(Theme.ui(10.5))
                    .foregroundStyle(Theme.accent)
                } else {
                    Text("Click any swara to set target")
                        .font(Theme.ui(10.5))
                        .foregroundStyle(Theme.muted.opacity(0.8))
                }
            }

            GeometryReader { geo in
                let rungs = Swara.allRungs
                let rowHeight = geo.size.height / CGFloat(rungs.count)

                ZStack(alignment: .topLeading) {
                    // Static 25-rung background (never re-renders at 20 Hz)
                    VStack(spacing: 0) {
                        ForEach(rungs) { swara in
                            let isTarget = tuner.targetSemitone == swara.semitone
                            let isSa = swara.pitchClass == 0
                            HStack(spacing: 8) {
                                Text(swara.glyph)
                                    .font(Theme.devanagari(13, weight: isSa ? .semibold : .regular))
                                    .foregroundStyle(isSa ? Theme.accent : Theme.ink)
                                    .underline(swara.isKomal, color: Theme.ink)
                                    .frame(width: 26, alignment: .trailing)

                                Text(swara.roman)
                                    .font(Theme.ui(10.5, weight: isSa ? .semibold : .regular))
                                    .foregroundStyle(isSa ? Theme.accent : Theme.muted)
                                    .frame(width: 30, alignment: .leading)

                                Rectangle()
                                    .fill(isSa ? Theme.accent.opacity(0.45) : Theme.ruleFaint.opacity(0.6))
                                    .frame(height: isSa ? 1.2 : 0.6)

                                if isTarget {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: rowHeight)
                            .background(isTarget ? Theme.accent.opacity(0.10) : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                tuner.targetSemitone = (tuner.targetSemitone == swara.semitone) ? nil : swara.semitone
                            }
                        }
                    }

                    // Isolated 20 Hz live pitch indicator overlay
                    LivePitchLineOverlay(live: tuner.live, width: geo.size.width, height: geo.size.height, rowHeight: rowHeight)
                        .allowsHitTesting(false)
                }
            }
            .padding(.vertical, 8)
            .background(Theme.paper)
            .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 1))
        }
    }
}

// MARK: - Isolated 20 Hz Pitch Visuals

private struct LivePitchLineOverlay: View {
    let live: TunerTelemetry
    let width: CGFloat
    let height: CGFloat
    let rowHeight: CGFloat

    var body: some View {
        if let midiFloat = live.midiFloat {
            let clamped = min(12.5, max(-12.5, midiFloat))
            let y = (12.0 - clamped) * rowHeight + rowHeight * 0.5
            let color: Color = live.onTarget ? Color(hex: 0x2E7D4F) : Color(hex: 0xB8860B)

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(color)
                    .frame(height: 2.5)
                Circle()
                    .fill(color)
                    .frame(width: 9, height: 9)
                    .offset(x: 68)
            }
            .position(x: width / 2, y: min(max(4, y), height - 4))
            .animation(.linear(duration: 0.045), value: y)
        }
    }
}

private struct LivePitchReadoutCard: View {
    let live: TunerTelemetry
    let targetSemitone: Int?

    var body: some View {
        let inTuneColor = Color(hex: 0x2E7D4F)
        let activeColor: Color = live.onTarget ? inTuneColor : Theme.ink

        VStack(alignment: .leading, spacing: 14) {
            Text("LIVE PITCH")
                .font(Theme.ui(10, weight: .medium))
                .tracking(2.0)
                .foregroundStyle(Theme.muted)

            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if let semi = live.nearestSemitone {
                    let swara = Swara(semitone: semi)
                    Text(swara.glyph)
                        .font(Theme.devanagari(44, weight: .medium))
                        .foregroundStyle(activeColor)
                        .underline(swara.isKomal, color: activeColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(swara.roman)
                            .font(Theme.display(22, weight: .medium))
                            .foregroundStyle(activeColor)
                        Text(centsDescription(live.cents))
                            .font(Theme.ui(12, weight: .medium))
                            .foregroundStyle(live.onTarget ? inTuneColor : Theme.muted)
                    }
                } else {
                    Text("—")
                        .font(Theme.display(44))
                        .foregroundStyle(Theme.muted.opacity(0.5))
                    Text("Sing a sustained note")
                        .font(Theme.ui(13))
                        .foregroundStyle(Theme.muted)
                }

                Spacer()

                if let hz = live.pitchHz {
                    Text(String(format: "%.1f Hz", hz))
                        .font(Theme.mono(13))
                        .foregroundStyle(Theme.muted)
                }
            }

            // -50 to +50 cents meter
            GeometryReader { geo in
                let mid = geo.size.width * 0.5
                let clamped = min(50, max(-50, live.cents))
                let offset = CGFloat(clamped / 50.0) * mid
                ZStack {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.taalBg)
                    // ±12¢ target band
                    Rectangle()
                        .fill(inTuneColor.opacity(0.18))
                        .frame(width: geo.size.width * 0.24)
                    Rectangle()
                        .fill(Theme.ruleFaint)
                        .frame(width: 1)
                    if live.pitchHz != nil {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(live.onTarget ? inTuneColor : Theme.accent)
                            .frame(width: 6, height: 14)
                            .offset(x: offset)
                            .animation(.linear(duration: 0.045), value: offset)
                    }
                }
            }
            .frame(height: 14)

            // Target hold bar (when a target swara is selected)
            if let target = targetSemitone {
                let swara = Swara(semitone: target)
                let progress = min(1.0, live.holdSeconds / TunerEngine.targetHoldGoal)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Hold target: \(swara.glyph) (\(swara.roman))")
                            .font(Theme.ui(11, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Text(String(format: "%.1f / %.0fs", live.holdSeconds, TunerEngine.targetHoldGoal))
                            .font(Theme.mono(11))
                            .foregroundStyle(live.onTarget ? inTuneColor : Theme.muted)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(Theme.taalBg)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(inTuneColor)
                                .frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 8)
                }
            }
        }
        .padding(18)
        .background(Theme.paper)
        .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 1))
    }

    private func centsDescription(_ c: Double) -> String {
        if abs(c) <= 3 { return "In tune" }
        let rounded = Int(abs(c).rounded())
        return c > 0 ? "+\(rounded)¢ sharp" : "-\(rounded)¢ flat"
    }
}

// MARK: - Scrollable Riyaz Session Summary Card

private struct RiyazSummaryCard: View {
    let summary: RiyazSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("RIYAZ SUMMARY")
                    .font(Theme.ui(10, weight: .medium))
                    .tracking(2.0)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Text("\(summary.score)% in tune")
                    .font(Theme.display(18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }

            Text(summary.feedback)
                .font(Theme.display(14))
                .foregroundStyle(Theme.ink)

            HStack(spacing: 16) {
                statPill(label: "Total", value: formatDuration(summary.totalSeconds))
                statPill(label: "Voiced", value: formatDuration(summary.voicedSeconds))
                statPill(label: "In tune", value: formatDuration(summary.inTuneSeconds))
            }

            if !summary.needsWork.isEmpty {
                let names = summary.needsWork.map { "\($0.swara.glyph) (\($0.swara.roman))" }.joined(separator: ", ")
                Text("Needs work: \(names)")
                    .font(Theme.ui(11.5))
                    .foregroundStyle(Theme.danger)
            }

            if !summary.stats.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(summary.stats) { st in
                            HStack {
                                Text("\(st.swara.glyph) \(st.swara.roman)")
                                    .font(Theme.devanagari(13))
                                    .frame(width: 72, alignment: .leading)
                                Text(formatDuration(st.sungSeconds))
                                    .font(Theme.mono(11))
                                    .foregroundStyle(Theme.muted)
                                    .frame(width: 54, alignment: .trailing)
                                Text("\(Int((st.accuracy * 100).rounded()))%")
                                    .font(Theme.mono(11))
                                    .foregroundStyle(st.accuracy >= 0.7 ? Color(hex: 0x2E7D4F) : Theme.ink)
                                    .frame(width: 44, alignment: .trailing)
                                Spacer()
                                Text(String(format: "best %.1fs", st.bestHold))
                                    .font(Theme.ui(11))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
        }
        .padding(18)
        .background(Theme.paper)
        .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 1))
    }

    private func statPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(Theme.ui(9))
                .tracking(1.4)
                .foregroundStyle(Theme.muted)
            Text(value)
                .font(Theme.mono(12))
                .foregroundStyle(Theme.ink)
        }
    }

    private func formatDuration(_ sec: Double) -> String {
        let s = Int(sec.rounded())
        return s >= 60 ? "\(s / 60)m \(s % 60)s" : "\(s)s"
    }
}
