//
//  AccountSettingsView.swift
//  Lumistora
//
//  Account hub: identity (phone + @username), optional Apple link, legal
//  documents, blocked users, and the in-app account deletion required by App
//  Store Guideline 5.1.1(v).
//

import SwiftUI

struct AccountSettingsView: View {
    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var profile = ProfileManager.shared

    @State private var showSetup = false
    @State private var showLinkApple = false
    @State private var showReauth = false
    @State private var showDeleteConfirm = false
    @State private var deleting = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            identitySection

            // Legal
            Section("Legal") {
                Link("Privacy Policy", destination: LegalLinks.privacyPolicy)
                Link("Terms of Use (EULA)", destination: LegalLinks.termsOfUse)
            }

            // Safety
            Section("Safety") {
                NavigationLink("Blocked senders") { BlockedSendersView() }
                Text("You can report or block a sender from your inbox.")
                    .font(.caption).foregroundColor(.secondary)
            }

            // Danger zone
            if auth.hasDurableIdentity {
                Section {
                    Button(role: .destructive) { showDeleteConfirm = true } label: {
                        if deleting { ProgressView() } else { Text("Delete account") }
                    }
                    .disabled(deleting)
                } footer: {
                    Text("Permanently deletes your account, your username, active shares, and the data on this device. This cannot be undone.")
                }
            }

            if let errorMessage {
                Section { Text(errorMessage).foregroundColor(.red).font(.footnote) }
            }
        }
        .navigationTitle("Account")
        .sheet(isPresented: $showSetup) { IdentitySetupView() }
        .sheet(isPresented: $showLinkApple) {
            NavigationStack {
                SignInPromptView(onSignedIn: { showLinkApple = false })
                    .environmentObject(auth)
                    .presentationDetents([.medium])
            }
        }
        .sheet(isPresented: $showReauth) {
            NavigationStack {
                PhoneAuthView(onVerified: { showReauth = false; deleteAccount() })
                    .environmentObject(auth)
                    .navigationTitle("Confirm it's you")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .alert("Delete account?", isPresented: $showDeleteConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { deleteAccount() }
        } message: {
            Text("This permanently removes your account, username, and data.")
        }
    }

    @ViewBuilder private var identitySection: some View {
        Section("Account") {
            if auth.hasDurableIdentity {
                if let handle = profile.username, !handle.isEmpty {
                    Label("@\(handle)", systemImage: "person.crop.circle.fill")
                        .textSelection(.enabled)
                } else {
                    Button("Choose a username") { showSetup = true }
                }
                if let phone = auth.phoneNumber, !phone.isEmpty {
                    LabeledContent("Phone", value: phone)
                }
                // Apple is an optional recovery/sign-in method for accounts
                // whose primary phone identity has already been verified.
                if auth.isPhoneVerified && !auth.isLinkedWithApple {
                    Button("Link Sign in with Apple (optional)") { showLinkApple = true }
                        .font(.subheadline)
                }
            } else {
                Text("You're using Lumistora without an account. Verify your phone and pick a username to share and receive capsules.")
                    .font(.subheadline).foregroundColor(.secondary)
                Button("Set up sharing") { showSetup = true }
            }
        }
    }

    private func deleteAccount() {
        deleting = true
        errorMessage = nil
        Task {
            do {
                try await AccountService.shared.deleteAccount()
                AnalyticsService.shared.clearUser()
                await auth.signInAnonymouslyIfNeeded()
            } catch AccountServiceError.requiresRecentLogin {
                showReauth = true
            } catch {
                errorMessage = error.localizedDescription
            }
            deleting = false
        }
    }
}

struct BlockedSendersView: View {
    @State private var blocked: [String] = Array(ModerationService.shared.blockedIds)

    var body: some View {
        List {
            if blocked.isEmpty {
                Text("You haven't blocked anyone.").foregroundColor(.secondary)
            } else {
                ForEach(blocked, id: \.self) { id in
                    HStack {
                        Text(ModerationService.shared.displayName(for: id) ?? id)
                            .font(.subheadline).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Unblock") {
                            ModerationService.shared.unblock(senderId: id)
                            blocked.removeAll { $0 == id }
                        }
                        .font(.footnote)
                    }
                }
            }
        }
        .navigationTitle("Blocked senders")
    }
}
