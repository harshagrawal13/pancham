import SwiftUI

/// Configures custom performance order for structured forms without dirtying the composition on open.
struct PerformanceEditorView: View {
    @Bindable var composition: Composition
    @Environment(\.dismiss) private var dismiss

    private var displayedSteps: [PerformanceStep] {
        composition.performance.isEmpty ? composition.defaultPerformanceSteps() : composition.performance
    }

    private var isCustom: Bool { !composition.performance.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Playing order")
                        .font(Theme.serif(.heading))
                        .foregroundStyle(Theme.ink)
                    Text(isCustom ? "Your own order" : "Usual \(composition.form.displayName) order")
                        .font(Theme.ui(.body))
                        .foregroundStyle(Theme.ink)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Rectangle().fill(Theme.line).frame(height: 1)

            // Step list
            List {
                ForEach(Array(displayedSteps.enumerated()), id: \.element.id) { idx, step in
                    HStack(spacing: 12) {
                        Text("\(idx + 1).")
                            .font(Theme.ui(.label))
                            .foregroundStyle(Theme.soft)
                            .frame(width: 22, alignment: .trailing)

                        Text(stepLabel(step))
                            .font(Theme.ui(.body))
                            .foregroundStyle(Theme.ink)

                        Spacer()

                        Stepper(
                            "×\(step.repeats)",
                            value: Binding(
                                get: { step.repeats },
                                set: { newVal in
                                    mutateSteps(actionName: "Change Repeats") { steps in
                                        if steps.indices.contains(idx) {
                                            steps[idx].repeats = max(1, min(8, newVal))
                                        }
                                    }
                                }
                            ),
                            in: 1...8
                        )
                        .font(Theme.ui(.label))
                        .fixedSize()

                        Button(role: .destructive) {
                            mutateSteps(actionName: "Remove Performance Step") { steps in
                                if steps.indices.contains(idx) {
                                    steps.remove(at: idx)
                                }
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressedStyle())
                        .help("Remove from the order")
                        .accessibilityLabel("Remove \(stepLabel(step)) from the order")
                    }
                    .padding(.vertical, 4)
                }
                .onMove { from, to in
                    mutateSteps(actionName: "Reorder Performance") { steps in
                        steps.move(fromOffsets: from, toOffset: to)
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)

            Rectangle().fill(Theme.line).frame(height: 1)

            // Footer
            HStack {
                Menu("Add a line") {
                    ForEach(Array(composition.sections.enumerated()), id: \.offset) { si, section in
                        let secName = section.name.isEmpty ? "Section \(si + 1)" : section.name
                        let notationIndices = section.lines.indices.filter { section.lines[$0].type == .notation }
                        ForEach(Array(notationIndices.enumerated()), id: \.offset) { nIdx, li in
                            let line = section.lines[li]
                            let label = line.label.isEmpty ? "\(secName) \(nIdx + 1)" : "\(secName) · \(line.label)"
                            Button(label) {
                                mutateSteps(actionName: "Add Performance Step") { steps in
                                    steps.append(PerformanceStep(section: si, line: li, repeats: 1))
                                }
                            }
                        }
                    }
                }
                .fixedSize()

                Spacer()

                if isCustom {
                    Button("Back to the usual order") {
                        composition.withUndo(actionName: "Reset Performance Order") {
                            composition.performance = []
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 480, height: 460)
        .background(Theme.bg)
    }

    private func mutateSteps(actionName: String, _ edit: (inout [PerformanceStep]) -> Void) {
        composition.withUndo(actionName: actionName) {
            var working = composition.performance.isEmpty
                ? composition.defaultPerformanceSteps()
                : composition.performance
            edit(&working)
            composition.performance = working
        }
    }

    private func stepLabel(_ step: PerformanceStep) -> String {
        guard composition.sections.indices.contains(step.section),
              composition.sections[step.section].lines.indices.contains(step.line) else {
            return "— (removed line)"
        }
        let section = composition.sections[step.section]
        let line = section.lines[step.line]
        let isMukhda = composition.mukhda.map { $0.section == step.section && $0.line == step.line } ?? false
        let secName = section.name.isEmpty ? "Section \(step.section + 1)" : section.name

        if !line.label.isEmpty {
            return isMukhda ? "\(secName) · \(line.label) (mukhda)" : "\(secName) · \(line.label)"
        }
        let num = section.lines[...step.line].filter { $0.type == .notation }.count
        return isMukhda ? "\(secName) \(num) · mukhda" : "\(secName) \(num)"
    }
}
