//
//  IdentitySetupView.swift
//  Lumistora
//
//  One sheet that walks a user from "no durable identity" to "ready to share":
//  verify phone → choose @username. Presented wherever sharing/receiving needs a
//  real identity. The final confirmation remains visible until the user taps
//  Continue sharing, then the presenting workflow resumes.
//

import SwiftUI

struct IdentitySetupView: View {
    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var profile = ProfileManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var usernameJustClaimed = false
    @State private var navigationTask: Task<Void, Never>?

    private var needsPhone: Bool { !auth.isPhoneVerified }
    private var needsUsername: Bool { !profile.hasUsername }

    var body: some View {
        NavigationStack {
            Group {
                if needsPhone {
                    PhoneAuthView()
                } else if needsUsername {
                    UsernameSetupView(onDone: usernameClaimed)
                } else {
                    readyView
                }
            }
            .navigationTitle("Set up sharing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .onDisappear { navigationTask?.cancel() }
    }

    private var readyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 52)).foregroundStyle(.green)
            Text(usernameJustClaimed ? "Username claimed" : "You're all set")
                .font(.title3).bold()
            if let handle = profile.username {
                Text("@\(handle) is yours")
                    .font(.headline)
                    .foregroundColor(.secondary)
            }
            Button("Open Story Light Repository") {
                openRepository()
            }
                .buttonStyle(.borderedProminent).padding(.top, 8)
            if usernameJustClaimed {
                Text("Taking you to your Story Lights…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(.top, 32)
    }

    private func usernameClaimed() {
        usernameJustClaimed = true
        navigationTask?.cancel()
        navigationTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            await MainActor.run { openRepository() }
        }
    }

    private func openRepository() {
        navigationTask?.cancel()
        NotificationCenter.default.post(name: .openStoryLightRepository, object: nil)
        dismiss()
    }
}

extension Notification.Name {
    static let openStoryLightRepository = Notification.Name("lumistora.openStoryLightRepository")
}
