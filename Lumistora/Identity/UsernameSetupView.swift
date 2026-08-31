//
//  UsernameSetupView.swift
//  Lumistora
//
//  Telegram-style handle picker. Validates locally as the user types, debounces
//  a server availability check, then claims the handle + publishes this device's
//  E2E public key via ProfileManager.
//

import SwiftUI

struct UsernameSetupView: View {
    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var profile = ProfileManager.shared
    var onDone: () -> Void = {}

    @State private var handle = ""
    @State private var availability: Availability = .idle
    @State private var working = false
    @State private var errorMessage: String?
    @State private var checkTask: Task<Void, Never>?

    private enum Availability: Equatable {
        case idle, checking, available, taken, invalid(String)
    }

    private var normalized: String? {
        ProfileManager.validate(handle).normalized
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "at.circle.fill").font(.system(size: 48)).foregroundStyle(.tint)
            Text("Choose your username").font(.title3).bold()
            Text("This is how friends find you to share capsules. You can change it later.")
                .font(.subheadline).foregroundColor(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)

            HStack(spacing: 4) {
                Text("@").font(.title3.bold()).foregroundColor(.secondary)
                TextField("username", text: $handle)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.title3)
                    .onChange(of: handle) { _ in onEdited() }
            }
            .padding(.vertical, 10).padding(.horizontal, 14)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal)

            statusLine
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)

            Button {
                claim()
            } label: {
                Label("Claim @\(normalized ?? "username")", systemImage: "checkmark.seal.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(availability != .available || working)
            .padding(.horizontal)

            if working {
                HStack(spacing: 10) {
                    StoryLightLoadingIndicator(size: 28)
                    Text("Claiming your username…")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
            Spacer()
        }
        .padding()
    }

    @ViewBuilder private var statusLine: some View {
        switch availability {
        case .idle:
            Text("5–32 chars · letters, numbers, underscore").foregroundColor(.secondary)
        case .checking:
            Label("Checking…", systemImage: "hourglass").foregroundColor(.secondary)
        case .available:
            Label("@\(normalized ?? "") is available", systemImage: "checkmark.circle.fill")
                .foregroundColor(.green)
        case .taken:
            Label("That username is taken", systemImage: "xmark.circle.fill").foregroundColor(.red)
        case .invalid(let reason):
            Label(reason, systemImage: "exclamationmark.circle").foregroundColor(.orange)
        }
    }

    // MARK: - Actions

    private func onEdited() {
        errorMessage = nil
        checkTask?.cancel()
        switch ProfileManager.validate(handle) {
        case .invalid(let reason):
            availability = handle.isEmpty ? .idle : .invalid(reason)
        case .valid:
            availability = .checking
            checkTask = Task {
                try? await Task.sleep(nanoseconds: 400_000_000) // debounce
                if Task.isCancelled { return }
                let ok = await profile.checkAvailability(handle)
                if Task.isCancelled { return }
                await MainActor.run { availability = ok ? .available : .taken }
            }
        }
    }

    private func claim() {
        working = true; errorMessage = nil
        Task {
            do {
                _ = try await profile.register(username: handle, displayName: auth.displayName)
                onDone()
            } catch {
                errorMessage = error.localizedDescription
            }
            working = false
        }
    }
}
