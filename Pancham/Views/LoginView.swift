import SwiftUI

struct LoginView: View {
    let session: AuthSession

    private enum Step { case email, code }

    @State private var step: Step = .email
    @State private var email: String = ""
    @State private var code: String = ""
    @State private var busy: Bool = false
    @State private var error: String?
    @State private var activeTask: Task<Void, Never>?
    @FocusState private var focusedField: Step?

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            VStack {
                HStack {
                    Text("Pancham · पंचम")
                    Spacer()
                    Text("Bhātkhaṇḍe Notation")
                }
                .font(Theme.ui(10))
                .tracking(3)
                .textCase(.uppercase)
                .foregroundStyle(Theme.muted)
                .padding(28)
                Spacer()
            }

            VStack(spacing: 0) {
                Text("A Manuscript for Riyaz")
                    .font(Theme.ui(10))
                    .tracking(3)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.muted)
                    .padding(.bottom, 18)

                PanchamStackedLockup(markSize: 80)

                Rectangle().fill(Theme.ink).frame(width: 40, height: 1).padding(.vertical, 22)

                if step == .email {
                    emailForm
                } else {
                    codeForm
                }

                if let error {
                    Text(error)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                        .padding(.top, 14)
                }
            }
            .padding(.init(top: 48, leading: 52, bottom: 44, trailing: 52))
            .frame(width: 460)
            .background(Theme.paper)
            .overlay(alignment: .top) { PaperTopRule().frame(height: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
            .shadow(color: .black.opacity(0.14), radius: 50, y: 16)
        }
        .frame(minWidth: 720, minHeight: 680)
        .onAppear {
            DispatchQueue.main.async { focusedField = .email }
        }
        .onDisappear {
            activeTask?.cancel()
            activeTask = nil
        }
    }

    private var emailForm: some View {
        VStack(spacing: 14) {
            Text("Sign in with your email to sync your notations.")
                .font(Theme.display(15))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)

            TextField("you@example.com", text: $email)
                .textFieldStyle(.plain)
                .font(Theme.ui(14))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.gridBg)
                .overlay(Rectangle().strokeBorder(Theme.ink, lineWidth: 1))
                .focused($focusedField, equals: .email)
                .disabled(busy)
                .onSubmit { sendCode() }

            Button(action: sendCode) {
                HStack(spacing: 8) {
                    if busy { ProgressView().controlSize(.small) }
                    Text(busy ? "Sending code…" : "Send sign-in code")
                        .font(Theme.ui(13, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.ink)
                .foregroundStyle(Theme.paper)
            }
            .buttonStyle(.plain)
            .disabled(busy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var codeForm: some View {
        VStack(spacing: 14) {
            Text("Enter the 6-digit code sent to \(email.trimmingCharacters(in: .whitespacesAndNewlines)).")
                .font(Theme.display(15))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)

            TextField("123456", text: $code)
                .textFieldStyle(.plain)
                .font(Theme.mono(20))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.gridBg)
                .overlay(Rectangle().strokeBorder(Theme.ink, lineWidth: 1))
                .focused($focusedField, equals: .code)
                .disabled(busy)
                .onSubmit { verifyCode() }

            Button(action: verifyCode) {
                HStack(spacing: 8) {
                    if busy { ProgressView().controlSize(.small) }
                    Text(busy ? "Signing in…" : "Sign in")
                        .font(Theme.ui(13, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.ink)
                .foregroundStyle(Theme.paper)
            }
            .buttonStyle(.plain)
            .disabled(busy || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            HStack(spacing: 16) {
                Button("Resend code") { sendCode() }
                    .buttonStyle(.plain)
                    .font(Theme.ui(12))
                    .foregroundStyle(Theme.accent)
                    .disabled(busy)

                Button("Use a different email") {
                    activeTask?.cancel()
                    activeTask = nil
                    error = nil
                    code = ""
                    step = .email
                    DispatchQueue.main.async { focusedField = .email }
                }
                .buttonStyle(.plain)
                .font(Theme.ui(12))
                .foregroundStyle(Theme.muted)
                .disabled(busy)
            }
            .padding(.top, 4)
        }
    }

    private func sendCode() {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !busy else { return }
        activeTask?.cancel()
        busy = true
        error = nil
        activeTask = Task {
            do {
                try await session.requestCode(email: trimmed)
                guard !Task.isCancelled else { return }
                step = .code
                DispatchQueue.main.async { focusedField = .code }
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func verifyCode() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !trimmedCode.isEmpty, !busy else { return }
        activeTask?.cancel()
        busy = true
        error = nil
        activeTask = Task {
            do {
                try await session.verify(email: trimmedEmail, code: trimmedCode)
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
