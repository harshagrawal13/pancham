import SwiftUI

/// Practises the alankars one after another, showing only the one being sung.
struct AlankarView: View {
    let playback: PlaybackEngine

    @State private var composition = Alankar.composition()
    /// The tempo last practised at.
    @AppStorage("riyazBPM") private var bpm = Double(Alankar.bpm)
    @State private var notationTempo: Double?

    private static let matras = TaalID.teentaal.matras

    /// The matra being played, counted from the start of the practice. Nil before anything is.
    private var matra: Int? {
        guard let row = playback.currentStep, let cell = playback.current?.cell else { return nil }
        return row * Self.matras + cell
    }

    var body: some View {
        let index = Alankar.index(atMatra: matra ?? 0)
        let alankar = Alankar.all[index]
        let start = Alankar.starts[index]

        ZStack {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alankar.direction.rawValue.capitalized)
                            .font(Theme.display(26, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        Text("\(alankar.length) notes at a time")
                            .font(Theme.ui(12))
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    TransportControls(composition: composition, playback: playback, loops: true)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
                .background(Theme.paper)
                Rectangle().fill(Theme.ruleFaint).frame(height: 1)

                if let error = playback.audioError {
                    Text(error)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.danger)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Theme.danger.opacity(0.08))
                }

                AlankarPicker(selected: index) { play(from: Alankar.starts[$0]) }
                    .padding(.top, 18)

                PhraseStaircase(alankar: alankar, beat: matra.map { $0 - start }) { play(from: start + $0) }
                    .frame(maxWidth: 860, maxHeight: .infinity)
                    .padding(.horizontal, 44)
                    .padding(.vertical, 18)

                TeentaalStrip(matra: matra.map { $0 % Self.matras })
                    .frame(maxWidth: 860)
                    .padding(.horizontal, 44)
                    .padding(.bottom, 22)
            }

            CountdownOverlay(playback: playback)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            playback.togglePause(composition: composition, loops: true)
            return .handled
        }
        .onAppear {
            notationTempo = playback.tempoOverride
            playback.tempoOverride = bpm == Double(Alankar.bpm) ? nil : bpm
            playback.cue(composition)
        }
        .onChange(of: playback.tempoOverride) { _, tempo in
            bpm = tempo ?? Double(Alankar.bpm)
        }
        .onDisappear {
            playback.stop()
            playback.tempoOverride = notationTempo
        }
    }

    private func play(from matra: Int) {
        let (row, cell) = matra.quotientAndRemainder(dividingBy: Self.matras)
        playback.seek(composition, stepIndex: row, cell: cell, loops: true)
    }
}

/// The whole practice in order, named by how many notes each phrase has.
private struct AlankarPicker: View {
    let selected: Int
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 28) {
            ForEach(Alankar.Direction.allCases, id: \.self) { direction in
                HStack(spacing: 10) {
                    Text(direction.rawValue.capitalized)
                        .font(Theme.ui(12, weight: .medium))
                        .foregroundStyle(Alankar.all[selected].direction == direction ? Theme.ink : Theme.muted)
                    HStack(spacing: 4) {
                        ForEach(Alankar.all.indices.filter { Alankar.all[$0].direction == direction }, id: \.self) { index in
                            choice(index)
                        }
                    }
                }
            }
        }
    }

    private func choice(_ index: Int) -> some View {
        let isSelected = index == selected
        let alankar = Alankar.all[index]
        let name = "\(alankar.direction.rawValue.capitalized), \(alankar.length) notes at a time"
        return Button { onSelect(index) } label: {
            Text("\(alankar.length)")
                .font(Theme.ui(13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Theme.paper : Theme.ink)
                .frame(width: 32, height: 28)
                .background(isSelected ? Theme.accent : Theme.paper, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isSelected ? Theme.accent : Theme.ruleFaint, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One phrase per row, each a note further along the saptak than the one above. The row being sung stands out.
private struct PhraseStaircase: View {
    let alankar: Alankar
    /// The beat being played, counted from the alankar's first note.
    let beat: Int?
    let onSelect: (Int) -> Void

    private static let saptak = 8

    var body: some View {
        let phrases = alankar.phrases
        let sung = phrases.count * alankar.length
        let rests = alankar.beats.count - sung
        let row = beat.map { min($0 / alankar.length, phrases.count - 1) }

        Grid(horizontalSpacing: 6, verticalSpacing: 8) {
            ForEach(phrases.indices, id: \.self) { p in
                GridRow {
                    ForEach(0..<(Self.saptak + rests), id: \.self) { column in
                        if phrases[p].indices.contains(column - p) {
                            let position = p * alankar.length + column - p
                            note(phrases[p][column - p], isNow: beat == position, inRow: row == p)
                                .onTapGesture { onSelect(position) }
                        } else if p == phrases.count - 1, column >= Self.saptak {
                            rest(isNow: beat == sung + column - Self.saptak)
                        } else {
                            Color.clear.frame(maxWidth: 88, maxHeight: 60)
                        }
                    }
                }
                .opacity(row == nil || row == p ? 1 : 0.55)
            }
        }
    }

    private func note(_ text: String, isNow: Bool, inRow: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(isNow ? Theme.accent : Theme.gridBg)
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isNow ? Theme.accent : (inRow ? Theme.ink : Theme.ruleFaint), lineWidth: inRow ? 1.25 : 1)
            RenderedCell(text: text, baseSize: 25, color: isNow ? Theme.paper : Theme.ink)
                .offset(y: 4)       // the font leaves more room below the letters than above
        }
        .frame(maxWidth: 88, maxHeight: 60)
        .contentShape(Rectangle())
    }

    private func rest(isNow: Bool) -> some View {
        Text("rest")
            .font(Theme.display(15, italic: true))
            .foregroundStyle(isNow ? Theme.accent : Theme.muted)
            .frame(maxWidth: 88, maxHeight: 60)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isNow ? Theme.accent : Theme.ruleFaint, style: StrokeStyle(lineWidth: isNow ? 1.5 : 1, dash: [4, 3]))
            )
    }
}

/// The cycle's sixteen beats in their four groups, with the one being played filled in.
private struct TeentaalStrip: View {
    let matra: Int?

    var body: some View {
        let taal = TaalID.teentaal
        HStack(spacing: 18) {
            ForEach(0..<4, id: \.self) { group in
                VStack(alignment: .leading, spacing: 5) {
                    Text(["Sam", "2", "Khali", "3"][group])
                        .font(Theme.ui(10.5, weight: .medium))
                        .foregroundStyle(group == 0 ? Theme.accent : Theme.muted)
                    HStack(spacing: 4) {
                        ForEach(0..<(taal.matras / 4), id: \.self) { beat in
                            let isNow = matra == group * 4 + beat
                            Capsule()
                                .fill(isNow ? (group == 0 && beat == 0 ? Theme.accent : Theme.ink) : Theme.ruleFaint.opacity(0.7))
                                .frame(height: 6)
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
