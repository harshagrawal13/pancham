import SwiftUI

/// The Riyaz mode: the alankars to begin from, the stage while the music plays, and how the sessions went.
struct PhoneRiyaz: View {
    let session: RiyazSession

    private enum Place: Hashable { case practice, breakdown }

    @State private var path: [Place] = []

    private var isOnStage: Bool {
        guard session.isOpen, !session.page.isTanpura else { return false }
        let playback = session.playback
        return session.isListening || session.isGrading || playback.isPlaying || playback.isPaused || playback.countdown != nil
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if isOnStage {
                    PhoneStage(session: session)
                } else {
                    RiyazHome(session: session, onOpen: open, onAll: { path = [.practice] })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !session.isGrading {
                    Dock(source: .riyaz(session), playback: session.playback, onPlay: session.togglePlay)
                }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .toolbarVisibility(isOnStage ? .hidden : .automatic, for: .tabBar)
            .navigationDestination(for: Place.self, destination: page)
        }
        .onChange(of: session.page, initial: true) { _, page in
            // The breakdown comes by itself when a session has been graded.
            if page == .breakdown, path.last != .breakdown { path = [.breakdown] }
        }
        .onChange(of: path) { _, path in
            guard session.isOpen, !session.page.isTanpura else { return }
            if path.isEmpty, session.page != .alankar { session.go(to: AlankarSession.passes[session.pass].start) }
            if path.last == .practice { session.showPractice() }
        }
    }

    private func open(_ breakdown: Breakdown) {
        session.show(breakdown)
        if path.last != .breakdown { path.append(.breakdown) }
    }

    @ViewBuilder
    private func page(_ place: Place) -> some View {
        Group {
            switch place {
            case .practice:
                PracticeView(log: session.log, onOpen: open).navigationTitle("Your practice")
            case .breakdown:
                if let breakdown = session.breakdown {
                    BreakdownView(breakdown: breakdown, tempo: Int(session.playback.effectiveBPM), isLatest: session.isLatest,
                                  onBack: {}) { session.playback.tempoOverride = Double($0) }
                        .navigationTitle("How it went")
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .background(Theme.bg)
    }
}

/// Before the music: how the last session went, and where to begin.
private struct RiyazHome: View {
    let session: RiyazSession
    let onOpen: (Breakdown) -> Void
    let onAll: () -> Void

    var body: some View {
        let chosen = AlankarSession.passes[session.pass].alankar
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Riyaz").font(Theme.serif(.display)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    if !session.log.sessions.isEmpty {
                        Button(action: onAll) {
                            Image(systemName: "calendar")
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.ink)
                                .frame(width: Theme.touch, height: Theme.touch)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Your practice")
                    }
                }
                .padding(.bottom, 8)

                if let last = session.log.sessions.last(where: { $0.score != nil }), let breakdown = last.breakdown {
                    LastSession(session: last) { onOpen(breakdown) }.padding(.bottom, 24)
                }

                Text("Choose where to begin, press play and sing along.")
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.soft)
                    .padding(.bottom, 8)

                ForEach(Alankar.all.indices, id: \.self) { index in
                    let isOn = index == chosen
                    Button { session.go(toAlankar: index) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(index + 1)")
                                .monospacedDigit()
                                .foregroundStyle(isOn ? Theme.accent : Theme.soft)
                                .frame(width: 24, alignment: .trailing)
                            Text(Alankar.all[index].name).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .font(Theme.ui(.body, weight: isOn ? .medium : .regular))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(isOn ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                .padding(.horizontal, -12)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 12)
        }
    }
}

private struct LastSession: View {
    let session: PracticeSession
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Text("\(session.score ?? 0)").font(Theme.serif(.display)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.score.map(Breakdown.grade) ?? "").font(Theme.ui(.body, weight: .medium)).foregroundStyle(Theme.ink)
                    Text("Last session, \(session.start.formatted(.relative(presentation: .named)))")
                        .font(Theme.ui(.label))
                        .foregroundStyle(Theme.soft)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.soft)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.side, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
