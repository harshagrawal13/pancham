import SwiftUI

/// Everything about a song but its notation.
struct SongDetails: View {
    @Bindable var composition: Composition

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Name", "Untitled", $composition.title)
                    field("Raag", "Yaman", $composition.raga)
                    Picker("Taal", selection: Binding { composition.taal } set: { composition.changeTaal(to: $0) }) {
                        ForEach(TaalID.allCases) { Text($0.displayName).tag($0) }
                    }
                    field("Laya", "Madhya", $composition.laya)
                    field("Tempo", "120", Binding { composition.bpm } set: { composition.bpm = String($0.filter(\.isNumber).prefix(3)) })
                        .keyboardType(.numberPad)
                    Picker("Form", selection: Binding { composition.form } set: { composition.changeForm(to: $0) }) {
                        ForEach(CompositionForm.allCases) { Text($0.displayName).tag($0) }
                    }
                }
                Section("Sections") {
                    ForEach(composition.sections) { SectionName(section: $0) }
                        .onDelete { offsets in
                            for id in offsets.map({ composition.sections[$0].id }) where composition.sections.count > 1 {
                                composition.removeSection(id: id)
                            }
                        }
                        .deleteDisabled(composition.sections.count < 2)
                    Button("Add a section") { composition.addSection() }
                }
                Section("Notes") {
                    TextField("Anything to remember about this song", text: $composition.notes, axis: .vertical).lineLimit(2...12)
                }
            }
            .font(Theme.ui(.body))
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.accent)
    }

    private func field(_ label: String, _ example: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(example)).multilineTextAlignment(.trailing).foregroundStyle(Theme.ink)
        }
    }
}

private struct SectionName: View {
    @Bindable var section: CompositionSection

    var body: some View {
        TextField("Name", text: $section.name, prompt: Text("स्थायी")).font(Theme.serif(for: section.name.isEmpty ? "स्थायी" : section.name, .body))
    }
}
