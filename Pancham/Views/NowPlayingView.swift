import SwiftUI

struct KaraokeCell: Identifiable, Sendable {
    let id: Int
    let tokens: [SwaraToken]
    let lyric: String
    let lyricIsDevanagari: Bool
}

struct KaraokeLine: Identifiable, Sendable {
    var id: Int { stepIndex }
    let stepIndex: Int
    let section: Int
    let notationLine: Int
    let sectionName: String
    let isSectionStart: Bool
    let displayLabel: String
    let hasLyrics: Bool
    let cells: [KaraokeCell]

    @MainActor
    static func build(_ composition: Composition) -> [KaraokeLine] {
        let units = composition.performanceUnits()
        var result: [KaraokeLine] = []
        var seenStepIndices = Set<Int>()
        var lastSection: Int? = nil

        for unit in units {
            // Collapse repeated consecutive plays of the same step into one visual row
            // (highlighted across all repeats of that stepIndex).
            guard !seenStepIndices.contains(unit.stepIndex) else { continue }
            seenStepIndices.insert(unit.stepIndex)

            guard composition.sections.indices.contains(unit.section),
                  composition.sections[unit.section].lines.indices.contains(unit.line) else { continue }
            let sec = composition.sections[unit.section]
            let nLine = sec.lines[unit.line]
            let nextLyricLine: Line? = {
                let nextIdx = unit.line + 1
                if sec.lines.indices.contains(nextIdx), sec.lines[nextIdx].type == .lyric {
                    return sec.lines[nextIdx]
                }
                return nil
            }()

            let cells: [KaraokeCell] = nLine.cells.indices.map { ci in
                let rawNote = nLine.cells[ci].text
                let rawLyric = nextLyricLine.flatMap { ci < $0.cells.count ? $0.cells[ci].text : nil } ?? ""
                let isDeva = rawLyric.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
                return KaraokeCell(
                    id: ci,
                    tokens: SwaraParser.parse(cell: rawNote),
                    lyric: rawLyric,
                    lyricIsDevanagari: isDeva
                )
            }

            let hasLyrics = cells.contains { !$0.lyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let num = sec.lines[...unit.line].filter { $0.type == .notation }.count
            let label = nLine.label.isEmpty ? "\(num)" : nLine.label
            let isSecStart = lastSection != unit.section
            lastSection = unit.section

            result.append(KaraokeLine(
                stepIndex: unit.stepIndex,
                section: unit.section,
                notationLine: unit.line,
                sectionName: sec.name.isEmpty ? "Section \(unit.section + 1)" : sec.name,
                isSectionStart: isSecStart,
                displayLabel: label,
                hasLyrics: hasLyrics,
                cells: cells
            ))
        }
        return result
    }
}

struct NowPlayingView: View {
    let composition: Composition
    @Bindable var playback: PlaybackEngine
    let onClose: () -> Void

    @State private var lines: [KaraokeLine] = []
    @State private var showSettings = false

    private let gutterWidth: CGFloat = 52
    private static let bpmPresets: [Double] = [60, 80, 100, 120, 140, 160, 180, 200]
    private static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                Rectangle().fill(Theme.ruleFaint).frame(height: 1)

                if let err = playback.audioError {
                    Text(err)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.danger)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Theme.danger.opacity(0.08))
                }

                stickyTaalHeader
                    .padding(.horizontal, 44)
                    .padding(.top, 18)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(lines) { line in
                                KaraokeRowView(
                                    line: line,
                                    taal: composition.taal,
                                    gutterWidth: gutterWidth,
                                    playback: playback,
                                    onSeekCell: { ci in
                                        if playback.isPaused {
                                            playback.seek(stepIndex: line.stepIndex, cell: ci)
                                        }
                                    }
                                )
                                .id(line.stepIndex)
                            }
                        }
                        .padding(.horizontal, 44)
                        .padding(.vertical, 24)
                    }
                    .onChange(of: playback.currentStep) { _, step in
                        guard let step else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(step, anchor: .center)
                        }
                    }
                }
            }

            // 3-2-1 Countdown overlay
            if let count = playback.countdown {
                ZStack {
                    Theme.ink.opacity(0.28).ignoresSafeArea()
                    VStack(spacing: 8) {
                        Text("\(count)")
                            .font(Theme.display(84, weight: .medium))
                            .foregroundStyle(Theme.paper)
                        Text("Starting in \(Int(playback.effectiveBPM)) BPM")
                            .font(Theme.ui(12))
                            .tracking(1.4)
                            .foregroundStyle(Theme.paper.opacity(0.85))
                    }
                    .padding(.horizontal, 48)
                    .padding(.vertical, 32)
                    .background(Theme.ink.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .transition(.opacity)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            playback.togglePause(composition: composition)
            return .handled
        }
        .onKeyPress(.escape) {
            playback.stop()
            onClose()
            return .handled
        }
        .onAppear {
            lines = KaraokeLine.build(composition)
            playback.play(composition, withCountdown: true)
        }
        .onChange(of: composition.revision) { _, _ in
            lines = KaraokeLine.build(composition)
        }
        .onDisappear {
            playback.stop()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(composition.title.isEmpty ? "Untitled" : composition.title)
                    .font(Theme.devanagari(20, weight: .medium))
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 6) {
                    if !composition.raga.isEmpty {
                        Text(composition.raga)
                    }
                    Text("· \(composition.taal.name)")
                    Text("· ♩ = \(Int(playback.effectiveBPM))")
                }
                .font(Theme.ui(11))
                .foregroundStyle(Theme.muted)
            }

            Spacer()

            // Transport controls
            HStack(spacing: 8) {
                Button {
                    playback.togglePause(composition: composition)
                } label: {
                    Label(
                        (playback.isPlaying || playback.countdown != nil) ? "Pause" : (playback.isPaused ? "Resume" : "Replay"),
                        systemImage: (playback.isPlaying || playback.countdown != nil) ? "pause.fill" : "play.fill"
                    )
                    .font(Theme.ui(12, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.ink)
                    .foregroundStyle(Theme.paper)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)

                Button {
                    playback.restart(composition)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .padding(7)
                        .background(Theme.paper)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ruleFaint, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Restart")

                Button {
                    showSettings.toggle()
                } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.paper)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ruleFaint, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showSettings, arrowEdge: .bottom) {
                    settingsPopover
                }

                Button {
                    playback.stop()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .padding(7)
                }
                .buttonStyle(.plain)
                .help("Close (Esc)")
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
        .background(Theme.paper)
    }

    private var stickyTaalHeader: some View {
        let taal = composition.taal
        let vibhagEnds = taal.vibhagEndIndices
        let markers = taal.markers
        let beatNumbers = taal.beatNumbers
        let matras = taal.matras

        return HStack(spacing: 0) {
            Color.clear.frame(width: gutterWidth)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(0..<matras, id: \.self) { i in
                        let marker = i < markers.count ? markers[i] : ""
                        Text(marker)
                            .font(Theme.ui(10, weight: marker == "X" ? .semibold : .regular))
                            .foregroundStyle(marker == "X" ? Theme.accent : Theme.muted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 18)
                            .overlay(alignment: .trailing) {
                                if i < matras - 1 {
                                    let isV = vibhagEnds.contains(i)
                                    Rectangle().fill(isV ? Theme.ink : Theme.gridRule).frame(width: isV ? 1.25 : 0.5)
                                }
                            }
                    }
                }
                .background(Theme.taalBg)

                HStack(spacing: 0) {
                    ForEach(0..<matras, id: \.self) { i in
                        let beatNum = i < beatNumbers.count ? beatNumbers[i] : (i + 1)
                        Text("\(beatNum)")
                            .font(Theme.ui(9.5, weight: beatNum == 1 ? .semibold : .regular))
                            .foregroundStyle(beatNum == 1 ? Theme.accent : Theme.muted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 16)
                            .overlay(alignment: .trailing) {
                                if i < matras - 1 {
                                    let isV = vibhagEnds.contains(i)
                                    Rectangle().fill(isV ? Theme.ink : Theme.gridRule).frame(width: isV ? 1.25 : 0.5)
                                }
                            }
                    }
                }
                .background(Theme.taalBg.opacity(0.65))
            }
            .overlay(Rectangle().strokeBorder(Theme.ink, lineWidth: 1))
        }
    }

    private func beatVolume(_ label: String, _ volume: Binding<Float>) -> some View {
        HStack {
            Text(label).font(Theme.ui(12)).frame(width: 56, alignment: .leading)
            Slider(value: volume, in: 0...1)
        }
    }

    private var settingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PLAYBACK SETTINGS")
                .font(Theme.ui(10, weight: .medium))
                .tracking(2.0)
                .foregroundStyle(Theme.muted)

            // Instrument
            HStack {
                Text("Voice").font(Theme.ui(12)).foregroundStyle(Theme.ink)
                Spacer()
                Picker("", selection: $playback.instrument) {
                    ForEach(PlaybackEngine.Instrument.allCases) { inst in
                        Text(inst.displayName).tag(inst)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            // Sa (Scale)
            HStack {
                Text("Sa").font(Theme.ui(12)).foregroundStyle(Theme.ink)
                Spacer()
                Picker("", selection: $playback.tonicMidi) {
                    ForEach(Array(PlaybackEngine.tonicRange), id: \.self) { midi in
                        let name = Self.noteNames[midi % 12]
                        let oct = (midi / 12) - 1
                        Text("\(name)\(oct)").tag(midi)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
            }

            // Tempo
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Tempo").font(Theme.ui(12)).foregroundStyle(Theme.ink)
                    Spacer()
                    Button("-5") {
                        playback.tempoOverride = max(PlaybackEngine.minBPM, playback.effectiveBPM - 5)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Text("\(Int(playback.effectiveBPM)) BPM")
                        .font(Theme.mono(12))
                        .frame(width: 64)

                    Button("+5") {
                        playback.tempoOverride = min(PlaybackEngine.maxBPM, playback.effectiveBPM + 5)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                HStack(spacing: 4) {
                    ForEach(Self.bpmPresets, id: \.self) { preset in
                        Button("\(Int(preset))") {
                            playback.tempoOverride = preset
                        }
                        .buttonStyle(.plain)
                        .font(Theme.ui(10))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Int(playback.effectiveBPM) == Int(preset) ? Theme.accent : Theme.taalBg)
                        .foregroundStyle(Int(playback.effectiveBPM) == Int(preset) ? Theme.paper : Theme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }

                if playback.tempoOverride != nil {
                    Button("Reset to score tempo") {
                        playback.tempoOverride = nil
                    }
                    .buttonStyle(.plain)
                    .font(Theme.ui(10.5))
                    .foregroundStyle(Theme.accent)
                }
            }

            Divider()

            // Melody volume
            HStack {
                Text("Melody").font(Theme.ui(12)).frame(width: 56, alignment: .leading)
                Slider(value: $playback.instrumentVolume, in: 0...1)
            }

            // Tanpura drone toggle + volume
            Toggle("Tanpura drone", isOn: $playback.droneEnabled)
                .font(Theme.ui(12))

            if playback.droneEnabled {
                HStack {
                    Text("Drone").font(Theme.ui(12)).frame(width: 56, alignment: .leading)
                    Slider(value: $playback.droneVolume, in: 0...1)
                }
            }

            // Beat: tabla theka or click, and its volume
            HStack {
                Text("Beat").font(Theme.ui(12)).foregroundStyle(Theme.ink)
                Spacer()
                Picker("", selection: Binding(
                    get: { playback.beat.available(in: composition.taal) },
                    set: { playback.beat = $0 }
                )) {
                    ForEach(PlaybackEngine.Beat.allCases.filter { $0.available(in: composition.taal) == $0 }) { beat in
                        Text(beat.rawValue).tag(beat)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170, alignment: .trailing)
            }

            switch playback.beat.available(in: composition.taal) {
            case .tabla: beatVolume("Tabla", $playback.tablaVolume)
            case .click: beatVolume("Click", $playback.metronomeVolume)
            case .off:   EmptyView()
            }
        }
        .padding(16)
        .frame(width: 290)
        .background(Theme.paper)
    }
}

private struct KaraokeRowView: View {
    let line: KaraokeLine
    let taal: TaalID
    let gutterWidth: CGFloat
    let playback: PlaybackEngine
    let onSeekCell: (Int) -> Void

    var body: some View {
        let isActiveRow = playback.currentStep == line.stepIndex
        let activeCellIndex: Int? = (isActiveRow && playback.current?.section == line.section && playback.current?.line == line.notationLine)
            ? playback.current?.cell
            : nil
        let vibhagEnds = taal.vibhagEndIndices
        let total = line.cells.count

        VStack(alignment: .leading, spacing: 6) {
            if line.isSectionStart {
                HStack(spacing: 10) {
                    Color.clear.frame(width: gutterWidth)
                    Text(line.sectionName)
                        .font(Theme.devanagari(15, weight: .medium))
                        .foregroundStyle(Theme.accent)
                    Rectangle().fill(Theme.ruleFaint).frame(height: 1)
                }
            }

            HStack(spacing: 0) {
                Text(line.displayLabel)
                    .font(Theme.ui(11, weight: isActiveRow ? .semibold : .regular))
                    .foregroundStyle(isActiveRow ? Theme.accent : Theme.muted)
                    .frame(width: gutterWidth - 10, alignment: .trailing)
                    .padding(.trailing, 10)

                HStack(spacing: 0) {
                    ForEach(line.cells) { cell in
                        let isHot = activeCellIndex == cell.id
                        VStack(spacing: line.hasLyrics ? 4 : 0) {
                            precomputedSwaras(cell.tokens, size: line.hasLyrics ? 19 : 23, color: isHot ? Theme.paper : Theme.ink)
                            if line.hasLyrics {
                                Text(cell.lyric)
                                    .font(cell.lyricIsDevanagari ? Theme.devanagari(12.5) : Theme.display(13, italic: true))
                                    .foregroundStyle(isHot ? Theme.paper.opacity(0.92) : Theme.muted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: line.hasLyrics ? 62 : 52)
                        .background(isHot ? Theme.accent : (isActiveRow ? Theme.paper : Theme.gridBg.opacity(0.75)))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSeekCell(cell.id)
                        }
                        .overlay(alignment: .trailing) {
                            if cell.id < total - 1 {
                                let isV = vibhagEnds.contains(cell.id)
                                Rectangle()
                                    .fill(isV ? Theme.ink.opacity(0.65) : Theme.gridRule)
                                    .frame(width: isV ? 1.25 : 0.5)
                            }
                        }
                    }
                }
                .overlay(Rectangle().strokeBorder(isActiveRow ? Theme.ink : Theme.ruleFaint, lineWidth: isActiveRow ? 1.25 : 1))
            }
            .opacity(playback.currentStep == nil || isActiveRow ? 1.0 : 0.52)
        }
    }

    @ViewBuilder
    private func precomputedSwaras(_ tokens: [SwaraToken], size: CGFloat, color: Color) -> some View {
        if tokens.isEmpty {
            Color.clear.frame(height: size)
        } else {
            let scale: CGFloat = switch tokens.count {
            case 1:  1.0
            case 2:  0.78
            case 3:  0.68
            default: 0.56
            }
            HStack(spacing: 1) {
                ForEach(tokens) { tok in
                    SwaraView(token: tok, fontSize: size * scale, color: color)
                }
            }
            .minimumScaleFactor(0.72)
            .lineLimit(1)
        }
    }
}
