import SwiftUI

/// What the bar along the bottom plays: the open song, or the tanpura or riyaz.
enum SoundSource {
    case song(Composition)
    case riyaz(RiyazSession)
    case nothing

    /// The tanpura with no beat under it.
    @MainActor var isTanpura: Bool {
        if case .riyaz(let session) = self { return session.page.usesTuner }
        return false
    }

    @MainActor var isTheka: Bool {
        if case .riyaz(let session) = self { return session.page == .theka }
        return false
    }
}

/// The one bar that everything sounds through: play, what is on, its tempo and Sa, and the volume of each sound.
/// While writing, it holds the swaras instead.
struct SoundBar: View {
    let source: SoundSource
    @Bindable var playback: PlaybackEngine
    let writer: Writer
    let onPlay: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 24) {
            PlayRing(source: source, playback: playback, action: onPlay)
            NowText(source: source, playback: playback, writer: writer)
                .frame(maxWidth: .infinity, alignment: .leading)

            if writer.isWriting {
                SwaraPad(writer: writer, onDone: onDone).fixedSize()
            } else {
                controls.fixedSize()        // the title gives way, not the names of the sounds
            }
        }
        .padding(.leading, 24)
        .padding(.trailing, 36)
        .frame(height: 96)
        .background(Theme.bg)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var controls: some View {
        HStack(spacing: 28) {
            if case .riyaz(let session) = source, session.isListening {
                WordButton("Finish", isOn: true, onColor: Theme.accent) { session.finish() }
                    .help("End the session and see how it went")
            }
            if !source.isTanpura { TempoStep(playback: playback) }
            if case .riyaz(let session) = source {
                SaStep(sa: Binding { session.sa } set: { session.sa = $0 }, range: TunerEngine.saRange)
            } else {
                SaStep(sa: $playback.tonicMidi, range: PlaybackEngine.tonicRange)
            }
            HStack(spacing: 24) {
                if source.isTanpura, case .riyaz(let session) = source {
                    if session.page == .tanpura { tabla(session) }
                    TanpuraLevel(volume: Binding { session.tuner.droneVolume } set: { session.tuner.droneVolume = $0 })
                } else {
                    if source.isTheka, case .riyaz(let session) = source {
                        tabla(session)
                    } else {
                        Level(name: "Sitar", isOn: $playback.sitarEnabled, volume: $playback.sitarVolume)
                        BeatLevel(playback: playback)
                    }
                    if source.isTheka {
                        // The tabla without the tanpura is no use here, so it has no switch.
                        TanpuraLevel(volume: $playback.droneVolume)
                    } else {
                        Level(name: "Tanpura", isOn: $playback.droneEnabled, volume: $playback.droneVolume)
                    }
                }
            }
        }
    }

    /// Turning it on adds the theka to the tanpura, and off leaves the tanpura alone.
    private func tabla(_ session: RiyazSession) -> some View {
        Level(name: "Tabla", isOn: Binding { session.page == .theka } set: { session.openTanpura($0 ? .theka : .tanpura) },
              volume: $playback.tablaVolume)
    }
}

// MARK: - Play

/// The taal as a ring of dots, one for each matra, around the play button.
private struct PlayRing: View {
    let source: SoundSource
    let playback: PlaybackEngine
    let action: () -> Void

    private static let size: CGFloat = 78

    var body: some View {
        let isTanpura = source.isTanpura
        let isOn = isTanpura ? tanpuraIsOn : playback.isPlaying || playback.countdown != nil
        Button(action: action) {
            ZStack {
                ring(taal: taal, at: isTanpura ? nil : playback.current?.cell)
                Image(systemName: isOn ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.ink)
                    .offset(x: isOn ? 0 : 2)
            }
            .frame(width: Self.size, height: Self.size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isOn ? "Pause (Space)" : "Play (Space)")
        .accessibilityLabel(isOn ? "Pause" : "Play")
    }

    private var tanpuraIsOn: Bool {
        if case .riyaz(let session) = source { return session.tuner.droneOn }
        return false
    }

    private var taal: TaalID? {
        switch source {
        case .song(let composition): composition.taal
        case .riyaz(let session): session.page.usesTuner ? nil : RiyazSession.taal
        case .nothing: nil
        }
    }

    /// The groups stand a little apart. Sam is filled in the accent, and a khali is hollow.
    private func ring(taal: TaalID?, at now: Int?) -> some View {
        Canvas { context, size in
            guard let taal else {       // no beat to count
                context.stroke(Path(ellipseIn: CGRect(x: size.width / 2 - 28, y: size.height / 2 - 28, width: 56, height: 56)),
                               with: .color(Theme.track), lineWidth: 1.5)
                return
            }
            let groups = taal.vibhags
            let gap = 0.55
            let unit = 2 * Double.pi / (Double(groups.reduce(0, +)) + gap * Double(groups.count))
            var angle = -Double.pi / 2, matra = 0
            for group in groups {
                for _ in 0..<group {
                    let marker = taal.markers[matra]
                    let radius = marker == "X" ? 3.2 : marker == "0" ? 2.4 : 2
                    let center = CGPoint(x: size.width / 2 + 34 * cos(angle), y: size.height / 2 + 34 * sin(angle))
                    let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
                    if marker == "X" {
                        context.fill(dot, with: .color(Theme.accent))
                    } else if matra == now {
                        context.fill(dot, with: .color(Theme.ink))
                    } else if marker == "0" {
                        context.stroke(dot, with: .color(Theme.soft), lineWidth: 1.1)
                    } else {
                        context.fill(dot, with: .color(Theme.soft.opacity(0.55)))
                    }
                    if marker == "X", matra == now {
                        context.stroke(Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)),
                                       with: .color(Theme.accent), lineWidth: 1.2)
                    }
                    angle += unit
                    matra += 1
                }
                angle += gap * unit
            }
        }
    }
}

private struct NowText: View {
    let source: SoundSource
    let playback: PlaybackEngine
    let writer: Writer

    var body: some View {
        let title = title
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.serif(for: title, .heading)).foregroundStyle(Theme.ink)
            if let error = playback.audioError {
                Text(error).foregroundStyle(Theme.accent).lineLimit(2)
            } else {
                Text(detail).foregroundStyle(Theme.soft)
            }
        }
        .font(Theme.ui(.label))
        .lineLimit(1)
        .help(playback.audioError ?? "")
    }

    private var title: String {
        switch source {
        case .song(let composition):
            composition.title.isEmpty ? "Untitled" : composition.title
        case .riyaz(let session):
            switch session.page {
            case .tanpura, .voice: "Tanpura"
            case .theka: RiyazSession.taal.name
            case .practice, .breakdown: "Riyaz"
            case .alankar: "Alankar \(AlankarSession.passes[session.pass].alankar + 1)"
            }
        case .nothing: "Pancham"
        }
    }

    private var detail: String {
        if let count = playback.countdown { return "Starts in \(count)" }
        switch source {
        case .nothing:
            return "Choose a song, or make a new one"
        case .riyaz(let session):
            if let trouble = session.trouble { return trouble }
            switch session.page {
            case .tanpura, .voice: return "First string \(session.tuner.topString.rawValue)"
            case .theka: return "Tanpura and tabla"
            case .practice, .breakdown: return "Play starts a new session"
            case .alankar:
                let pass = AlankarSession.passes[session.pass]
                return "\(pass.voice.rawValue.capitalized), \(pass.direction.rawValue)" + (session.isListening ? ", listening to you" : "")
            }
        case .song(let composition):
            guard let row = writer.row ?? playback.currentRow ?? composition.rows(of: .notation).first,
                  composition.sections.indices.contains(row.section) else { return composition.taal.name }
            let section = composition.sections[row.section]
            let number = section.lines.prefix(row.line + 1).filter { $0.type == .notation }.count
            return [section.name, "line \(number)", playback.loopedStep == nil ? "" : "staying on this line"]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }
}

// MARK: - Tempo and Sa

private struct Stepped<Title: View, Value: View>: View {
    let name: String
    let canStep: (Int) -> Bool
    let onStep: (Int) -> Void
    let help: (less: String, more: String)
    @ViewBuilder let title: Title
    @ViewBuilder let value: Value

    var body: some View {
        VStack(spacing: 2) {
            title.font(Theme.ui(.label)).foregroundStyle(Theme.soft).frame(height: 16)
            HStack(spacing: 0) {
                StepButton(symbol: "minus", help: help.less, isEnabled: canStep(-1)) { onStep(-1) }
                value.font(Theme.ui(.body)).monospacedDigit().foregroundStyle(Theme.ink)
                StepButton(symbol: "plus", help: help.more, isEnabled: canStep(1)) { onStep(1) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

private struct StepButton: View {
    let symbol: String
    let help: String
    let isEnabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(!isEnabled ? Theme.track : hovering ? Theme.ink : Theme.soft)
                .frame(width: 30, height: 30)
                .background(hovering && isEnabled ? Theme.well : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(PressedStyle())
        .buttonRepeatBehavior(.enabled)
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The buttons move the tempo by 5. Clicking the number lets any tempo be typed, and once it differs from the written
/// one, the title is the way back.
private struct TempoStep: View {
    let playback: PlaybackEngine

    /// What is being typed. Nil when nothing is.
    @State private var typed: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        let range = PlaybackEngine.minBPM...PlaybackEngine.maxBPM
        let bpm = Int(playback.effectiveBPM)
        Stepped(name: "Tempo",
                canStep: { $0 < 0 ? playback.effectiveBPM > range.lowerBound : playback.effectiveBPM < range.upperBound },
                onStep: { typed = nil; set(playback.effectiveBPM + Double($0) * 5) },
                help: ("Slower", "Faster")) {
            if playback.tempoOverride != nil, playback.effectiveBPM != playback.writtenBPM {
                Button("Back to \(Int(playback.writtenBPM))") { typed = nil; playback.tempoOverride = nil }
                    .buttonStyle(PressedStyle())
                    .foregroundStyle(Theme.accent)
                    .help("Back to the written tempo")
            } else {
                Text("Tempo")
            }
        } value: {
            Group {
                if typed != nil {
                    TextField("Tempo", text: Binding { typed ?? "" } set: { typed = String($0.filter(\.isNumber).prefix(3)) })
                        .multilineTextAlignment(.center)
                        .ruledField(isFocused: isTyping)
                        .focused($isTyping)
                        .onSubmit(finish)
                        .onKeyPress(.escape) { typed = nil; return .handled }
                        .onChange(of: isTyping) { _, isTyping in if !isTyping { finish() } }
                } else {
                    Button {
                        typed = "\(bpm)"
                        DispatchQueue.main.async { isTyping = true }        // once the field is there
                    } label: {
                        Text("\(bpm)").frame(maxWidth: .infinity, minHeight: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(PressedStyle())
                    .help("Click to type a tempo")
                    .accessibilityLabel("\(bpm) beats a minute")
                }
            }
            .frame(width: 40)
        }
    }

    private func set(_ bpm: Double) {
        playback.tempoOverride = min(PlaybackEngine.maxBPM, max(PlaybackEngine.minBPM, bpm))
    }

    private func finish() {
        if let bpm = typed.flatMap(Double.init), bpm != playback.effectiveBPM { set(bpm) }
        typed = nil
    }
}

/// Moves Sa by a semitone, named as a note and as the harmonium key.
private struct SaStep: View {
    @Binding var sa: Int
    let range: ClosedRange<Int>

    var body: some View {
        Stepped(name: "Sa", canStep: { range.contains(sa + $0) }, onStep: { sa += $0 }, help: ("Lower Sa", "Raise Sa")) {
            Text("Sa")
        } value: {
            Text("\(TunerEngine.noteName(sa)), \(TunerEngine.harmoniumKey(sa))").frame(width: 100)
        }
    }
}

// MARK: - Volumes

/// A sound: its name turns it off and on, and the line under it sets how loud it is.
private struct Level: View {
    let name: String
    @Binding var isOn: Bool
    @Binding var volume: Float

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { isOn.toggle() } label: {
                HStack(spacing: 4) {
                    Text(name)
                    if !isOn { Image(systemName: "speaker.slash.fill").font(.system(size: 10)) }
                }
                    .font(Theme.ui(.label))
                    .foregroundStyle(isOn ? Theme.ink : Theme.soft)
                    .frame(height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isOn ? "Turn the \(name.lowercased()) off" : "Turn the \(name.lowercased()) on")
            .accessibilityAddTraits(isOn ? .isSelected : [])
            VolumeLine(name: name, volume: Binding { volume } set: { volume = $0; if !isOn { isOn = true } })
                .opacity(isOn ? 1 : 0.4)
        }
    }
}

private struct TanpuraLevel: View {
    @Binding var volume: Float

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tanpura").font(Theme.ui(.label)).foregroundStyle(Theme.ink).frame(height: 26)
            VolumeLine(name: "Tanpura", volume: $volume)
        }
    }
}

/// The beat is a tabla, a click or nothing.
private struct BeatLevel: View {
    @Bindable var playback: PlaybackEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                Picker("Beat", selection: $playback.beat) {
                    ForEach(PlaybackEngine.Beat.allCases) { Text($0 == .off ? "No beat" : $0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(playback.beat == .off ? "No beat" : playback.beat.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.soft)
                }
                .font(Theme.ui(.label))
                .foregroundStyle(playback.beat == .off ? Theme.soft : Theme.ink)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Tabla, click or no beat")
            VolumeLine(name: "Beat", volume: playback.beat == .click ? $playback.metronomeVolume : $playback.tablaVolume)
                .opacity(playback.beat == .off ? 0.4 : 1)
                .disabled(playback.beat == .off)
        }
    }
}

private struct VolumeLine: View {
    let name: String
    @Binding var volume: Float

    private static let width: CGFloat = 76

    @State private var hovering = false
    @GestureState private var isDragging = false

    var body: some View {
        let x = Self.width * CGFloat(volume)
        let handle: CGFloat = isDragging || hovering ? 14 : 10
        ZStack(alignment: .leading) {
            Rectangle().fill(Theme.track).frame(height: 2)
            Capsule().fill(Theme.ink).frame(width: x, height: 4)
            Circle().fill(Theme.ink).frame(width: handle, height: handle).offset(x: min(Self.width - handle, max(0, x - handle / 2)))
        }
        .frame(width: Self.width, height: 24)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($isDragging) { _, on, _ in on = true }.onChanged { volume = Float(min(1, max(0, $0.location.x / Self.width))) })
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: handle)
        .help("\(name) volume, \(Int((volume * 100).rounded())) percent")
        .accessibilityElement()
        .accessibilityLabel("\(name) volume")
        .accessibilityValue("\(Int((volume * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            volume = min(1, max(0, volume + (direction == .increment ? 0.1 : -0.1)))
        }
    }
}

// MARK: - Writing

private struct SwaraPad: View {
    let writer: Writer
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text("Space next matra, Tab words, Esc done")
                .font(Theme.ui(.body))
                .foregroundStyle(Theme.soft)
                .lineLimit(2)
                .frame(width: 150, alignment: .leading)
            HStack(spacing: 0) {
                ForEach(Array("SRGMPDN-"), id: \.self) { key in
                    PadKey(key: key) {
                        if writer.isInWords { writer.press(.tab) }
                        writer.press(.letter(key))
                    }
                }
            }
            WordButton("Done", isOn: true, action: onDone)
        }
    }
}

private struct PadKey: View {
    let key: Character
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                if let token = SwaraParser.parseToken(Substring(String(key))) {
                    SwaraView(token: token, fontSize: 21).frame(height: 26)
                }
                Text(String(key)).font(Theme.ui(.label)).foregroundStyle(Theme.soft)
            }
            .frame(width: 44, height: 56)
            .background(hovering ? Theme.line : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(key == "-" ? "Hold" : String(key))
    }
}
