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

    private static let folioDateString: String = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: Date())
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Eyebrow bar: form + raga + folio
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
                    .fixedSize()
                }

                if !composition.raga.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("· \(composition.raga)")
                        .font(Theme.ui(10))
                        .tracking(1.6)
                        .foregroundStyle(Theme.muted)
                }

                Spacer()

                Text("Folio 01 · \(Self.folioDateString)")
                    .font(Theme.ui(10))
                    .tracking(1.4)
                    .foregroundStyle(Theme.muted)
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

            // 4-column baseline-aligned metadata bar
            VStack(spacing: 0) {
                Rectangle().fill(Theme.ink).frame(height: 1)
                HStack(alignment: .metaPrimary, spacing: 20) {
                    metaColumn(label: "Rāga") {
                        if isRenderMode || isReadOnly {
                            Text(composition.raga.isEmpty ? "—" : composition.raga)
                                .font(Theme.display(16))
                                .foregroundStyle(Theme.ink)
                        } else {
                            TextField("e.g. Yaman", text: $composition.raga)
                                .textFieldStyle(.plain)
                                .font(Theme.display(16))
                                .foregroundStyle(Theme.ink)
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

                    metaColumn(label: "Laya") {
                        if isRenderMode || isReadOnly {
                            Text(composition.laya.isEmpty ? "—" : composition.laya)
                                .font(Theme.display(16))
                                .foregroundStyle(Theme.ink)
                        } else {
                            TextField("e.g. Madhya", text: $composition.laya)
                                .textFieldStyle(.plain)
                                .font(Theme.display(16))
                                .foregroundStyle(Theme.ink)
                        }
                    }

                    metaColumn(label: "Lay", secondary: "BPM") {
                        HStack(spacing: 4) {
                            Text("♩ =")
                                .font(Theme.display(15))
                                .foregroundStyle(Theme.muted)
                            if isRenderMode || isReadOnly {
                                Text(composition.bpm.isEmpty ? "—" : composition.bpm)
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
                .padding(.vertical, 12)
                Rectangle().fill(Theme.ruleFaint).frame(height: 1)
            }
        }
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
