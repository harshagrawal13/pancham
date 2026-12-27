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
        VStack(spacing: 0) {
            PanchamLogo(height: 104)
            Text(Edition.name)
                .font(Theme.serif(.display))
                .foregroundStyle(Theme.ink)
                .padding(.top, 18)

            VStack(spacing: 22) {
                Text(step == .email
                     ? "Sign in with your email to keep your songs on every \(Device.isPhone ? "iPhone and " : "")Mac you use."
                     : "Enter the 6-digit code sent to \(email.trimmingCharacters(in: .whitespacesAndNewlines)).")
                    .font(Theme.ui(.body))
                    .foregroundStyle(Theme.soft)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if step == .email {
                    TextField("Email", text: $email, prompt: Text(verbatim: "you@example.com"))
                        .font(Theme.ui(.body))
                        .ruledField(isFocused: focusedField == .email)
                        .focused($focusedField, equals: .email)
                        .textContentType(.username)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                        .onSubmit(sendCode)
                    SolidButton(busy ? "Sending…" : "Send me a code", action: sendCode)
                        .disabled(isEmpty(email))
                } else {
                    TextField("123456", text: $code)
                        .font(Theme.ui(.title))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .ruledField(isFocused: focusedField == .code)
                        .focused($focusedField, equals: .code)
                        .textContentType(.oneTimeCode)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onSubmit(verifyCode)
                    SolidButton(busy ? "Signing in…" : "Sign in", action: verifyCode)
                        .disabled(isEmpty(code))
                    HStack(spacing: 24) {
                        WordButton("Send it again", action: sendCode)
                        WordButton("Use another email", action: startOver)
                    }
                }

                if let hint = Edition.signInHint {
                    Text(verbatim: hint)
                        .font(Theme.ui(.body))
                        .foregroundStyle(Theme.soft)
                        .textSelection(.enabled)
                }

                if let error {
                    Text(error)
                        .font(Theme.ui(.body))
                        .foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 320)
            .padding(.top, 36)
            .disabled(busy)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .onAppear {
            DispatchQueue.main.async { focusedField = .email }
        }
        .onDisappear {
            activeTask?.cancel()
            activeTask = nil
        }
    }

    private func isEmpty(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func startOver() {
        activeTask?.cancel()
        activeTask = nil
        error = nil
        code = ""
        step = .email
        DispatchQueue.main.async { focusedField = .email }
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
