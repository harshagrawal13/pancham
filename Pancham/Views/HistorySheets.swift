import SwiftUI

struct HistoryView: View {
    let engine: SyncEngine
    let url: URL
    let name: String
    let canRestore: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var revisions: [RevisionInfo] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var restoringRev: Int?
    /// Asked about before it is restored.
    @State private var asked: RevisionInfo?
    @State private var actionTask: Task<Void, Never>?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("History")
                        .font(Theme.serif(.heading))
                        .foregroundStyle(Theme.ink)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(name)
                            .font(Theme.ui(.body))
                            .foregroundStyle(Theme.ink)
                        if !loading && loadError == nil {
                            Text("\(revisions.count) \(revisions.count == 1 ? "version" : "versions")")
                                .font(Theme.ui(.label))
                                .foregroundStyle(Theme.soft)
                        }
                    }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Rectangle().fill(Theme.line).frame(height: 1)

            if let actionError {
                inlineErrorBanner(actionError) { self.actionError = nil }
            }

            if loading {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Loading history…").font(Theme.ui(.label)).foregroundStyle(Theme.soft)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                VStack(spacing: 8) {
                    Text(loadError)
                        .font(Theme.ui(.label))
                        .foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await loadHistory() }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if revisions.isEmpty {
                Text("No versions yet. The first is kept once this song reaches the server.")
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.soft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(revisions) { rev in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text("Version \(rev.rev)")
                                    .font(Theme.ui(.body))
                                    .foregroundStyle(Theme.ink)
                                if rev.rev == revisions.first?.rev {
                                    Text("Current")
                                        .font(Theme.ui(.label))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Theme.accent.opacity(0.14))
                                        .foregroundStyle(Theme.accent)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }
                                if rev.deleted {
                                    Text("Deleted")
                                        .font(Theme.ui(.label))
                                        .foregroundStyle(Theme.accent)
                                }
                            }

                            HStack(spacing: 6) {
                                if let date = rev.createdAt {
                                    Text(Self.dateFormatter.string(from: date))
                                }
                                if let device = rev.device, !device.isEmpty {
                                    Text("· \(device)")
                                }
                                if let note = rev.note, !note.isEmpty {
                                    Text("· \(note)")
                                }
                            }
                            .font(Theme.ui(.label))
                            .foregroundStyle(Theme.soft)
                        }

                        Spacer()

                        if canRestore && rev.rev != revisions.first?.rev && !rev.deleted {
                            Button {
                                asked = rev
                            } label: {
                                if restoringRev == rev.rev {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Restore")
                                        .font(Theme.ui(.label))
                                }
                            }
                            .disabled(restoringRev != nil)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(width: 520, height: 460)
        .background(Theme.bg)
        .alert("Bring back version \(asked?.rev ?? 0)?", isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, presenting: asked) { rev in
            Button("Cancel", role: .cancel) {}
            Button("Restore") { restore(rev: rev.rev) }
        } message: { _ in
            Text("The song changes back to how it was then. The way it is now stays here too, so you can return to it.")
        }
        .task {
            await loadHistory()
        }
        .onDisappear {
            actionTask?.cancel()
            actionTask = nil
        }
    }

    private func loadHistory() async {
        loading = true
        loadError = nil
        do {
            revisions = try await engine.history(for: url)
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
        loading = false
    }

    private func restore(rev: Int) {
        actionTask?.cancel()
        restoringRev = rev
        actionError = nil
        actionTask = Task {
            do {
                try await engine.restore(url, toRevision: rev)
                guard !Task.isCancelled else { return }
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                actionError = error.localizedDescription
            }
            restoringRev = nil
        }
    }
}

struct RecentlyDeletedView: View {
    let engine: SyncEngine

    @Environment(\.dismiss) private var dismiss
    @State private var docs: [RemoteDoc] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var restoringID: UUID?
    @State private var actionTask: Task<Void, Never>?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recently deleted")
                        .font(Theme.serif(.heading))
                        .foregroundStyle(Theme.ink)
                    Text("Every deleted song is kept on the server and can be restored.")
                        .font(Theme.ui(.body))
                        .foregroundStyle(Theme.ink)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Rectangle().fill(Theme.line).frame(height: 1)

            if let actionError {
                inlineErrorBanner(actionError) { self.actionError = nil }
            }

            if loading {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Loading deleted songs…").font(Theme.ui(.label)).foregroundStyle(Theme.soft)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                VStack(spacing: 8) {
                    Text(loadError)
                        .font(Theme.ui(.label))
                        .foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await loadDeleted() }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if docs.isEmpty {
                Text("Nothing in Recently deleted.")
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.soft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(docs, id: \.id) { doc in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(doc.name)
                                    .font(Theme.ui(.body))
                                    .foregroundStyle(Theme.ink)
                                if doc.scope == .global {
                                    Text("Shared")
                                        .font(Theme.ui(.label))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Theme.words)
                                        .foregroundStyle(Theme.soft)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }
                            }
                            HStack(spacing: 6) {
                                if !doc.folder.isEmpty {
                                    Text(doc.folder)
                                }
                                if let date = doc.updatedAt {
                                    Text((doc.folder.isEmpty ? "" : "· ") + Self.dateFormatter.string(from: date))
                                }
                            }
                            .font(Theme.ui(.label))
                            .foregroundStyle(Theme.soft)
                        }

                        Spacer()

                        Button {
                            undelete(doc)
                        } label: {
                            if restoringID == doc.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Restore")
                                    .font(Theme.ui(.label))
                            }
                        }
                        .disabled(restoringID != nil)
                    }
                    .padding(.vertical, 6)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(width: 520, height: 460)
        .background(Theme.bg)
        .task {
            await loadDeleted()
        }
        .onDisappear {
            actionTask?.cancel()
            actionTask = nil
        }
    }

    private func loadDeleted() async {
        loading = true
        loadError = nil
        do {
            docs = try await engine.deletedNotations()
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
        loading = false
    }

    private func undelete(_ doc: RemoteDoc) {
        actionTask?.cancel()
        restoringID = doc.id
        actionError = nil
        actionTask = Task {
            do {
                try await engine.undelete(doc)
                guard !Task.isCancelled else { return }
                docs.removeAll { $0.id == doc.id }
            } catch is CancellationError {
                return
            } catch {
                actionError = error.localizedDescription
            }
            restoringID = nil
        }
    }
}

private func inlineErrorBanner(_ message: String, onDismiss: @escaping () -> Void) -> some View {
    HStack(spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(Theme.accent)
            .font(.system(size: 12))
        Text(message)
            .font(Theme.ui(.label))
            .foregroundStyle(Theme.ink)
            .lineLimit(2)
        Spacer()
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.soft)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressedStyle())
        .help("Close this message")
        .accessibilityLabel("Close this message")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(Theme.accent.opacity(0.10))
}
