//
//  PhoneAuthView.swift
//  Lumistora
//
//  Two-step phone verification: enter an E.164 number → receive an SMS code →
//  confirm. The phone credential is linked onto the anonymous account in place
//  (AuthManager), giving the user a durable identity without losing local data.
//

import SwiftUI
import FirebaseAuth

enum PhoneNumberInput {
    /// Accept common formatting characters but always submit strict ASCII E.164.
    static func normalizedE164(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let allowedFormatting = CharacterSet(charactersIn: "+-() ")
        guard trimmed.unicodeScalars.allSatisfy({
            CharacterSet.decimalDigits.contains($0) || allowedFormatting.contains($0)
        }) else { return nil }

        let digits = trimmed.compactMap(\.wholeNumberValue).map(String.init).joined()
        let candidate: String
        if trimmed.hasPrefix("+") {
            candidate = "+" + digits
        } else if trimmed.hasPrefix("00"), digits.count > 2 {
            candidate = "+" + digits.dropFirst(2)
        } else {
            return nil
        }

        guard candidate.range(of: #"^\+[1-9]\d{7,14}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return candidate
    }
}

struct PhoneAuthView: View {
    @EnvironmentObject private var auth: AuthManager
    var onVerified: () -> Void = {}

    private enum Phase { case number, code }

    @State private var phase: Phase = .number
    @State private var phoneNumber = "+"
    @State private var code = ""
    @State private var verificationID: String?
    @State private var working = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var resendSeconds = 0
    @State private var resendTask: Task<Void, Never>?

    private var normalizedPhoneNumber: String? { PhoneNumberInput.normalizedE164(phoneNumber) }
    private var phoneIsValid: Bool { normalizedPhoneNumber != nil }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: phase == .number ? "phone.circle.fill" : "message.circle.fill")
                .font(.system(size: 48)).foregroundStyle(.tint)

            switch phase {
            case .number: numberStep
            case .code: codeStep
            }

            if working {
                HStack(spacing: 10) {
                    StoryLightLoadingIndicator(size: 28)
                    Text(phase == .number ? "Requesting secure code…" : "Verifying code…")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
            if let statusMessage {
                Text(statusMessage).font(.footnote).foregroundColor(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
            Spacer()

            Text("We use your number only to verify your account and let friends share capsules with you. Standard SMS rates may apply.")
                .font(.caption2).foregroundColor(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
        }
        .padding()
        .onDisappear { resendTask?.cancel() }
    }

    // MARK: - Steps

    private var numberStep: some View {
        VStack(spacing: 14) {
            Text("Verify your phone").font(.title3).bold()
            Text("Enter your number with country code.")
                .font(.subheadline).foregroundColor(.secondary)

            if !auth.isPhoneAuthReady {
                HStack(spacing: 8) {
                    StoryLightLoadingIndicator(size: 22)
                    Text("Preparing secure verification…")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            TextField("+919876543210", text: $phoneNumber)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .multilineTextAlignment(.center)
                .font(.title3.monospacedDigit())
                .padding(.vertical, 10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
                .onChange(of: phoneNumber) { _, _ in
                    errorMessage = nil
                    statusMessage = nil
                }

            Button {
                sendCode()
            } label: {
                Label("Send code", systemImage: "paperplane.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!phoneIsValid || working || !auth.isPhoneAuthReady)
            .padding(.horizontal)
        }
    }

    private var codeStep: some View {
        VStack(spacing: 14) {
            Text("Enter the code").font(.title3).bold()
            Text("Code requested for \(phoneNumber).")
                .font(.subheadline).foregroundColor(.secondary)

            TextField("123456", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .multilineTextAlignment(.center)
                .font(.title.monospacedDigit())
                .padding(.vertical, 10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
                .onChange(of: code) { _, newValue in
                    code = String(newValue.filter(\.isNumber).prefix(6))
                }

            Button {
                confirm()
            } label: {
                Label("Verify", systemImage: "checkmark.shield.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(code.count != 6 || working)
            .padding(.horizontal)

            Button(resendSeconds > 0 ? "Resend code in \(resendSeconds)s" : "Resend code") {
                sendCode()
            }
            .font(.footnote)
            .disabled(resendSeconds > 0 || working)

            Button("Change number") {
                phase = .number
                code = ""
                errorMessage = nil
                statusMessage = nil
                resendTask?.cancel()
                resendSeconds = 0
            }
            .font(.footnote)
        }
    }

    // MARK: - Actions

    private func sendCode() {
        guard let e164 = normalizedPhoneNumber else {
            errorMessage = "Enter a valid number with country code, for example +919876543210."
            return
        }
        working = true; errorMessage = nil
        statusMessage = nil
        Task {
            do {
                phoneNumber = e164
                verificationID = try await auth.startPhoneVerification(e164)
                phase = .code
                statusMessage = "Firebase accepted the request. SMS delivery can take up to a minute."
                startResendCooldown()
            } catch {
                errorMessage = phoneAuthMessage(for: error)
            }
            working = false
        }
    }

    private func confirm() {
        working = true; errorMessage = nil
        statusMessage = nil
        Task {
            do {
                try await auth.confirmPhoneCode(code, verificationID: verificationID)
                onVerified()
            } catch {
                errorMessage = phoneAuthMessage(for: error)
            }
            working = false
        }
    }

    private func startResendCooldown() {
        resendTask?.cancel()
        resendSeconds = 60
        resendTask = Task {
            while !Task.isCancelled && resendSeconds > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                resendSeconds -= 1
            }
        }
    }

    private func phoneAuthMessage(for error: Error) -> String {
        let nsError = error as NSError
        let technicalMessage = nsError.localizedDescription.lowercased()
        if technicalMessage.contains("app delegate swizzling is disabled")
            || technicalMessage.contains("remote notification") && technicalMessage.contains("forward") {
            return "Lumistora couldn’t complete device verification this time. Please tap Send code again."
        }
        switch AuthErrorCode(rawValue: nsError.code) {
        case .notificationNotForwarded:
            return "Lumistora couldn’t complete device verification this time. Please tap Send code again."
        case .missingAppCredential, .invalidAppCredential, .appNotVerified:
            return "Lumistora couldn’t verify this device. Please try again; secure browser verification may open as a fallback."
        case .captchaCheckFailed:
            return "Firebase browser verification expired or failed. Please try Send code again."
        case .tooManyRequests, .quotaExceeded:
            return "Firebase has temporarily limited SMS requests. Wait before retrying; repeated requests will not send another code immediately."
        case .invalidPhoneNumber:
            return "Enter a valid phone number with country code, for example +919876543210."
        case .operationNotAllowed:
            return "Phone sign-in is not enabled for this Firebase project."
        case .networkError:
            return "The verification request could not reach Firebase. Check your connection and try again."
        default:
            return error.localizedDescription
        }
    }
}
