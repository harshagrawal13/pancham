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
                VStack(alignment: .leading, spacing: 3) {
                    Text("REVISION HISTORY")
                        .font(Theme.ui(10, weight: .medium))
                        .tracking(2.0)
                        .foregroundStyle(Theme.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(name)
                            .font(Theme.devanagari(18, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        if !loading && loadError == nil {
                            Text("\(revisions.count) \(revisions.count == 1 ? "version" : "versions")")
                                .font(Theme.ui(11))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Rectangle().fill(Theme.ruleFaint).frame(height: 1)

            if let actionError {
                inlineErrorBanner(actionError) { self.actionError = nil }
            }

            if loading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading history…").font(Theme.ui(12)).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                VStack(spacing: 10) {
                    Text(loadError)
                        .font(Theme.ui(13))
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await loadHistory() }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if revisions.isEmpty {
                Text("No revisions saved on the server yet.")
                    .font(Theme.display(15))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(revisions) { rev in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("Rev \(rev.rev)")
                                    .font(Theme.mono(12))
                                    .foregroundStyle(Theme.ink)
                                if rev.rev == revisions.first?.rev {
                                    Text("CURRENT")
                                        .font(Theme.ui(9, weight: .semibold))
                                        .tracking(1.2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Theme.accent.opacity(0.14))
                                        .foregroundStyle(Theme.accent)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }
                                if rev.deleted {
                                    Text("DELETED")
                                        .font(Theme.ui(9, weight: .semibold))
                                        .foregroundStyle(Theme.danger)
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
                            .font(Theme.ui(11))
                            .foregroundStyle(Theme.muted)
                        }

                        Spacer()

                        if canRestore && rev.rev != revisions.first?.rev && !rev.deleted {
                            Button {
                                restore(rev: rev.rev)
                            } label: {
                                if restoringRev == rev.rev {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Restore")
                                        .font(Theme.ui(11.5, weight: .medium))
                                }
                            }
                            .disabled(restoringRev != nil)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listStyle(.inset)
            }
        }
        .frame(width: 520, height: 460)
        .background(Theme.paper)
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
                VStack(alignment: .leading, spacing: 3) {
                    Text("RECENTLY DELETED")
                        .font(Theme.ui(10, weight: .medium))
                        .tracking(2.0)
                        .foregroundStyle(Theme.muted)
                    Text("Every deleted notation is kept on the server and can be restored.")
                        .font(Theme.display(14))
                        .foregroundStyle(Theme.ink)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Rectangle().fill(Theme.ruleFaint).frame(height: 1)

            if let actionError {
                inlineErrorBanner(actionError) { self.actionError = nil }
            }

            if loading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading deleted notations…").font(Theme.ui(12)).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                VStack(spacing: 10) {
                    Text(loadError)
                        .font(Theme.ui(13))
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await loadDeleted() }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if docs.isEmpty {
                Text("Nothing in Recently deleted.")
                    .font(Theme.display(15))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(docs, id: \.id) { doc in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(doc.name)
                                    .font(Theme.devanagari(15, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                if doc.scope == .global {
                                    Text("GLOBAL")
                                        .font(Theme.ui(9, weight: .semibold))
                                        .tracking(1.1)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Theme.taalBg)
                                        .foregroundStyle(Theme.muted)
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
                            .font(Theme.ui(11))
                            .foregroundStyle(Theme.muted)
                        }

                        Spacer()

                        Button {
                            undelete(doc)
                        } label: {
                            if restoringID == doc.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Restore")
                                    .font(Theme.ui(11.5, weight: .medium))
                            }
                        }
                        .disabled(restoringID != nil)
                    }
                    .padding(.vertical, 6)
                }
                .listStyle(.inset)
            }
        }
        .frame(width: 520, height: 460)
        .background(Theme.paper)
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
    HStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(Theme.danger)
            .font(.system(size: 12))
        Text(message)
            .font(Theme.ui(12))
            .foregroundStyle(Theme.ink)
            .lineLimit(2)
        Spacer()
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.muted)
        }
        .buttonStyle(.plain)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(Theme.danger.opacity(0.10))
}
