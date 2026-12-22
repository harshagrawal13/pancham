import SwiftUI

/// Riyaz practice screen with continuous tanpura drone and isolated 60fps vocal pitch tuner.
/// Static controls and the 25-rung ladder never re-render on 20 Hz pitch updates.
struct TanpuraView: View {
    @Bindable var tuner: TunerEngine
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                Rectangle().fill(Theme.ruleFaint).frame(height: 1)

                if let err = tuner.audioError {
                    Text(err)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.danger)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Theme.danger.opacity(0.08))
                }

                if tuner.micPermission == .denied {
                    micDeniedBanner
                }

                HStack(spacing: 24) {
                    // Left: 2-octave swara ladder with isolated live pitch overlay
                    ladderPanel
                        .frame(minWidth: 320, maxWidth: 420)

                    // Right: Drone controls, live readout, target hold, and riyaz session summary
                    VStack(alignment: .leading, spacing: 18) {
                        droneControlCard
                        LivePitchReadoutCard(live: tuner.live, targetSemitone: tuner.targetSemitone)
                        if let summary = tuner.lastSummary {
                            RiyazSummaryCard(summary: summary) {
                                tuner.startSession()
                            }
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(24)
            }
        }
        .onAppear {
            tuner.begin()
        }
        .onDisappear {
            tuner.end()
        }
    }

    // MARK: - Header (Static — Zero 20 Hz Invalidation)

    private var headerBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tanpura & Vocal Tuner")
                    .font(Theme.display(22, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text("Use headphones so the tanpura drone doesn't bleed into the microphone.")
                    .font(Theme.ui(11))
                    .foregroundStyle(Theme.muted)
            }

            Spacer()

            Button {
                if tuner.sessionActive {
                    tuner.endSession()
                } else {
                    tuner.startSession()
                }
            } label: {
                Label(
                    tuner.sessionActive ? "End Riyaz Session" : "Start Riyaz Session",
                    systemImage: tuner.sessionActive ? "stop.circle.fill" : "record.circle"
                )
                .font(Theme.ui(12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(tuner.sessionActive ? Theme.danger : Theme.accent)
                .foregroundStyle(Theme.paper)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)

            Button {
                tuner.end()
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .padding(7)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Close (Esc)")
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
        .background(Theme.paper)
    }

    private var micDeniedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "mic.slash.fill").foregroundStyle(Theme.danger)
            Text("Microphone access is denied. Enable Pancham in System Settings → Privacy & Security → Microphone to see live pitch.")
                .font(Theme.ui(12))
                .foregroundStyle(Theme.ink)
            Spacer()
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 10)
        .background(Theme.danger.opacity(0.10))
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
                    LivePitchLineOverlay(live: tuner.live, height: geo.size.height, rowHeight: rowHeight)
                        .allowsHitTesting(false)
                }
            }
            .padding(.vertical, 8)
            .background(Theme.paper)
            .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 1))
        }
    }

    // MARK: - Drone Control Card (Static)

    private var droneControlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("TANPURA DRONE")
                    .font(Theme.ui(10, weight: .medium))
                    .tracking(2.0)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Toggle("Drone", isOn: $tuner.droneOn)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(tuner.saNoteName) · \(tuner.saHarmoniumKey)")
                        .font(Theme.display(20, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    Text(String(format: "Sa = %.1f Hz", tuner.saHz))
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.muted)
                }

                Spacer()

                Stepper("", value: $tuner.tonicMidi, in: TunerEngine.saRange)
                    .labelsHidden()

                Picker("Top string", selection: $tuner.topString) {
                    ForEach(TanpuraTuning.FirstString.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 132)
            }

            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                Slider(value: $tuner.droneVolume, in: 0...1)
                    .disabled(!tuner.droneOn)
                Text("\(Int(tuner.droneVolume * 100))%")
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 34, alignment: .trailing)
            }
        }
        .padding(18)
        .background(Theme.paper)
        .overlay(Rectangle().strokeBorder(Theme.ruleFaint, lineWidth: 1))
    }
}

// MARK: - Isolated 20 Hz Pitch Visuals

private struct LivePitchLineOverlay: View {
    let live: TunerTelemetry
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
            .position(x: 190, y: min(max(4, y), height - 4))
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
    let onStartNew: () -> Void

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
