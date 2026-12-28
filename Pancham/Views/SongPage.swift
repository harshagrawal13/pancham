import SwiftUI

/// One song: its name, its sections as ruled tables, and its notes. Reading and writing share the page.
struct SongPage: View {
    @Bindable var composition: Composition
    let playback: PlaybackEngine
    let writer: Writer
    let isReadOnly: Bool
    let actions: PageActions
    let onWrite: () -> Void
    let onAddToLibrary: () -> Void
    let onRestart: () -> Void
    let onPlayingOrder: () -> Void
    let onHistory: () -> Void
    var isSaved: () -> Bool = { true }

    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isWriting = writer.isWriting
        let isQuiet = playback.isPlaying

        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .bottom, spacing: 24) {
                        SongHead(composition: composition, isWriting: isWriting)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        buttons(isWriting: isWriting)
                    }
                    .padding(.leading, NotationTable.gutter)
                    .opacity(isQuiet ? 0.35 : 1)

                    ForEach(Array(composition.sections.enumerated()), id: \.element.id) { index, section in
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHead(section: section, isWriting: isWriting,
                                        onRemove: composition.sections.count > 1 ? { composition.removeSection(id: section.id) } : nil)
                                .padding(.leading, NotationTable.gutter)
                                .opacity(isQuiet ? 0.35 : 1)
                            NotationTable(section: section, index: index, composition: composition, playback: playback,
                                          writer: writer, actions: actions)
                            if isWriting {
                                WordButton("Add a line") { composition.addLine(type: .notation, toSection: section.id) }
                                    .padding(.leading, NotationTable.gutter)
                            }
                        }
                        .padding(.top, 44)
                    }

                    if isWriting {
                        WordButton("Add a section") { composition.addSection() }
                            .padding(.leading, NotationTable.gutter)
                            .padding(.top, 20)
                    }

                    SongNotes(composition: composition, isWriting: isWriting)
                        .padding(.leading, NotationTable.gutter)
                        .padding(.top, 40)
                        .opacity(isQuiet ? 0.35 : 1)

                    if isWriting {
                        Shorthand()
                            .padding(.leading, NotationTable.gutter)
                            .padding(.top, 32)
                    }
                }
                .animation(.easeInOut(duration: 0.4), value: isQuiet)
                .frame(maxWidth: 1180)
                .padding(EdgeInsets(top: 36, leading: 16, bottom: 72, trailing: 40))
                .frame(maxWidth: .infinity)
            }
            .onChange(of: playback.currentRow) { _, row in
                guard let row, playback.isPlaying else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { scroller.scrollTo(row, anchor: .center) }
            }
            .onChange(of: writer.row) { _, row in
                // Once a line that was just added has been laid out.
                if let row { DispatchQueue.main.async { scroller.scrollTo(row) } }
            }
        }
        // Esc is done from the title, the fields and the notes too, not only from the page.
        .onKeyPress(.escape) {
            guard writer.isWriting else { return .ignored }
            onWrite()
            return .handled
        }
        .onAppear { composition.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in composition.undoManager = manager }
        .onChange(of: ObjectIdentifier(composition)) { _, _ in composition.undoManager = undoManager }
    }

    private func buttons(isWriting: Bool) -> some View {
        HStack(spacing: 16) {
            if isWriting { SaveMark(isSaved: isSaved) }
            if isReadOnly {
                WordButton("Add to my library", action: onAddToLibrary)
            } else {
                WordButton(isWriting ? "Done" : "Write", isOn: isWriting, action: onWrite)
                    .keyboardShortcut("r", modifiers: .command)
                    .help(isWriting ? "Finish writing (Esc)" : "Write on the page (⌘R)")
            }
            MoreMenu(label: "More for this song") {
                Button("Play from the beginning", action: onRestart)
                if !isReadOnly && composition.form.isStructured {
                    Button("Playing order…", action: onPlayingOrder)
                }
                Divider()
                Button("History…", action: onHistory)
            }
        }
    }
}

/// Apart from the page, so that a save never redraws it.
private struct SaveMark: View {
    let isSaved: () -> Bool

    var body: some View {
        Text(isSaved() ? "Saved" : "Saving…").font(Theme.ui(.label)).foregroundStyle(Theme.soft).fixedSize()
    }
}

private struct SongHead: View {
    @Bindable var composition: Composition
    let isWriting: Bool

    @FocusState private var isNaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isWriting {
                TextField("Name this song", text: $composition.title)
                    .focused($isNaming)
                    .font(Theme.serif(for: composition.title, .display))
                    .ruledField(isFocused: isNaming)
                    .onSubmit { isNaming = false }
                fields
            } else {
                let title = composition.title.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(title.isEmpty ? "Untitled" : title)
                    .font(Theme.serif(for: title, .display))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text([composition.raga, composition.taal.name, composition.laya, "\(composition.taal.matras) matras"]
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.soft)
            }
        }
    }

    /// In one row where there is room for it, otherwise in two.
    private var fields: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 16) { music; pace }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 16) { music }
                HStack(alignment: .bottom, spacing: 16) { pace }
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var music: some View {
        field("Raag", "Yaman", $composition.raga, width: 110)
        labelled("Taal") {
            Picker("Taal", selection: Binding { composition.taal } set: { composition.changeTaal(to: $0) }) {
                ForEach(TaalID.allCases) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    @ViewBuilder
    private var pace: some View {
        field("Laya", "Madhya", $composition.laya, width: 80)
        field("Tempo", "120", Binding { composition.bpm } set: { composition.bpm = String($0.filter(\.isNumber).prefix(3)) }, width: 48)
        labelled("Form") {
            Picker("Form", selection: Binding { composition.form } set: { composition.changeForm(to: $0) }) {
                ForEach(CompositionForm.allCases) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func field(_ label: String, _ example: String, _ text: Binding<String>, width: CGFloat) -> some View {
        labelled(label) {
            TextField(example, text: text)
                .font(Theme.ui(.body))
                .ruledField()
                .frame(width: width)
        }
    }

    private func labelled<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.ui(.label)).foregroundStyle(Theme.soft)
            content().frame(height: 32)
        }
    }
}

private struct SectionHead: View {
    @Bindable var section: CompositionSection
    let isWriting: Bool
    /// Nil for the only section.
    let onRemove: (() -> Void)?

    var body: some View {
        if isWriting {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                TextField("स्थायी", text: $section.name)
                    .font(Theme.serif(for: section.name.isEmpty ? "स्थायी" : section.name, .heading))
                    .ruledField()
                    .frame(maxWidth: 260)
                if let onRemove { WordButton("Remove", action: onRemove).help("Remove this section") }
            }
        } else if !section.name.trimmingCharacters(in: .whitespaces).isEmpty {
            Text(section.name).font(Theme.serif(for: section.name, .heading)).foregroundStyle(Theme.ink)
        }
    }
}

private struct SongNotes: View {
    @Bindable var composition: Composition
    let isWriting: Bool

    var body: some View {
        if isWriting {
            VStack(alignment: .leading, spacing: 6) {
                Text("Notes").font(Theme.ui(.label)).foregroundStyle(Theme.soft)
                TextField("Anything to remember about this song", text: $composition.notes, axis: .vertical)
                    .font(Theme.ui(.body))
                    .lineLimit(1...12)
                    .ruledField()
            }
            .frame(maxWidth: 640)
        } else if !composition.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(composition.notes)
                .font(Theme.ui(.body))
                .lineSpacing(4)
                .foregroundStyle(Theme.soft)
                .textSelection(.enabled)
                .frame(maxWidth: 640, alignment: .leading)
        }
    }
}

/// How to type the swaras that have no key in the bar.
private struct Shorthand: View {
    private static let items = [("r g d n", "komal"), ("M'", "tivra Ma"), (".S", "mandra"), ("^S", "taar"), ("-", "hold")]

    var body: some View {
        HStack(spacing: 24) {
            ForEach(Self.items, id: \.0) { code, meaning in
                HStack(spacing: 8) {
                    Text(code).foregroundStyle(Theme.ink)
                    Text(meaning).foregroundStyle(Theme.soft)
                }
            }
        }
        .font(Theme.ui(.body))
    }
}
