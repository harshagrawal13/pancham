import SwiftUI

private struct MetaPrimaryAlignment: AlignmentID {
    static func defaultValue(in d: ViewDimensions) -> CGFloat {
        d[.firstTextBaseline]
    }
}

extension VerticalAlignment {
    static let metaPrimary = VerticalAlignment(MetaPrimaryAlignment.self)
}

struct MetaHeaderView: View {
    @Bindable var composition: Composition
    let isRenderMode: Bool
    let isReadOnly: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Eyebrow: form
            HStack(spacing: 6) {
                if isRenderMode || isReadOnly {
                    Text(composition.form.displayName.uppercased())
                        .font(Theme.ui(10, weight: .medium))
                        .tracking(2.2)
                        .foregroundStyle(Theme.accent)
                } else {
                    Menu {
                        ForEach(CompositionForm.allCases) { f in
                            Button {
                                composition.changeForm(to: f)
                            } label: {
                                if f == composition.form {
                                    Label(f.displayName, systemImage: "checkmark")
                                } else {
                                    Text(f.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(composition.form.displayName.uppercased())
                                .font(Theme.ui(10, weight: .medium))
                                .tracking(2.2)
                                .foregroundStyle(Theme.accent)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Theme.accent.opacity(0.75))
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }

            // Title (no empty placeholder leakage in render mode, no duplicate line)
            VStack(alignment: .leading, spacing: 4) {
                if isRenderMode || isReadOnly {
                    let trimmed = composition.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    Text(trimmed.isEmpty ? "Untitled" : trimmed)
                        .font(Theme.devanagari(32, weight: .medium))
                        .foregroundStyle(Theme.ink)
                } else {
                    TextField("Composition Title", text: $composition.title)
                        .textFieldStyle(.plain)
                        .font(Theme.devanagari(32, weight: .medium))
                        .foregroundStyle(Theme.ink)
                }
            }

            // Baseline-aligned metadata bar; reading shows only what has been filled in
            VStack(spacing: 0) {
                Rectangle().fill(Theme.ink).frame(height: 1)
                HStack(alignment: .metaPrimary, spacing: 20) {
                    if shows(composition.raga) {
                        metaColumn(label: "Rāga") {
                            if isRenderMode || isReadOnly {
                                Text(composition.raga)
                                    .font(Theme.display(16))
                                    .foregroundStyle(Theme.ink)
                            } else {
                                TextField("e.g. Yaman", text: $composition.raga)
                                    .textFieldStyle(.plain)
                                    .font(Theme.display(16))
                                    .foregroundStyle(Theme.ink)
                            }
                        }
                    }

                    metaColumn(label: "Tāl", secondary: "\(composition.taal.matras) मात्रा") {
                        if isRenderMode || isReadOnly {
                            Text(composition.taal.name)
                                .font(Theme.display(16))
                                .foregroundStyle(Theme.ink)
                        } else {
                            Picker("", selection: Binding(
                                get: { composition.taal },
                                set: { composition.changeTaal(to: $0) }
                            )) {
                                ForEach(TaalID.allCases) { t in
                                    Text(t.displayName).tag(t)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .font(Theme.display(15))
                            .fixedSize()
                        }
                    }

                    if shows(composition.laya) {
                        metaColumn(label: "Laya") {
                            if isRenderMode || isReadOnly {
                                Text(composition.laya)
                                    .font(Theme.display(16))
                                    .foregroundStyle(Theme.ink)
                            } else {
                                TextField("e.g. Madhya", text: $composition.laya)
                                    .textFieldStyle(.plain)
                                    .font(Theme.display(16))
                                    .foregroundStyle(Theme.ink)
                            }
                        }
                    }

                    if shows(composition.bpm) {
                        metaColumn(label: "Tempo", secondary: "BPM") {
                            HStack(spacing: 4) {
                                Text("♩ =")
                                    .font(Theme.display(15))
                                    .foregroundStyle(Theme.muted)
                                if isRenderMode || isReadOnly {
                                    Text(composition.bpm)
                                        .font(Theme.display(16))
                                        .foregroundStyle(Theme.ink)
                                } else {
                                    TextField("120", text: Binding(
                                        get: { composition.bpm },
                                        set: { newVal in
                                            let filtered = newVal.filter { $0.isNumber }
                                            composition.bpm = String(filtered.prefix(3))
                                        }
                                    ))
                                    .textFieldStyle(.plain)
                                    .font(Theme.display(16))
                                    .foregroundStyle(Theme.ink)
                                    .frame(width: 48)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
                Rectangle().fill(Theme.ruleFaint).frame(height: 1)
            }
        }
    }

    private func shows(_ value: String) -> Bool {
        !(isRenderMode || isReadOnly) || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func metaColumn<Content: View>(
        label: String,
        secondary: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(Theme.ui(9.5, weight: .medium))
                .tracking(2.0)
                .foregroundStyle(Theme.muted)
            content()
                .alignmentGuide(.metaPrimary) { d in d[.firstTextBaseline] }
            if let secondary {
                Text(secondary)
                    .font(Theme.ui(10))
                    .foregroundStyle(Theme.muted.opacity(0.85))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
