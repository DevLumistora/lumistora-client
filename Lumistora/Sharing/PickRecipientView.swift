//
//  PickRecipientView.swift
//  Lumistora
//
//  In-app share entry point: gate on a verified identity + EULA, look up a
//  recipient by @username, confirm, then encrypt + send the capsule directly to
//  them. Replaces the old copy-a-link flow — nothing leaves the app.
//

import SwiftUI

struct PickRecipientView: View {
    let album: AlbumEntity

    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var profile = ProfileManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var handle = ""
    @State private var recipient: UserLookupResponse?
    @State private var looking = false
    @State private var sending = false
    @State private var sent = false
    @State private var errorMessage: String?
    @State private var showSetup = false
    @State private var showLegal = false
    @State private var recentRecipients: [UserLookupResponse] = []

    private let recentRecipientsKey = "lumistora.sharing.recentRecipients.v1"

    var body: some View {
        NavigationStack {
            Group {
                if sent {
                    sentView
                } else if !auth.hasDurableIdentity || !profile.hasUsername {
                    setupGate
                } else if !LegalAcceptance.hasAccepted {
                    legalGate
                } else {
                    pickStep
                }
            }
            .navigationTitle("Share capsule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $showSetup) { IdentitySetupView() }
            .sheet(isPresented: $showLegal) {
                LegalGateView(onAccept: { showLegal = false }, onCancel: { showLegal = false })
            }
            .onAppear { loadRecentRecipients() }
        }
    }

    // MARK: - Gates

    private var setupGate: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 46)).foregroundStyle(.tint)
            Text("Set up sharing").font(.title3).bold()
            Text("Verify your phone and pick a username so friends can receive your capsules securely.")
                .font(.subheadline).foregroundColor(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
            Button("Get started") { showSetup = true }.buttonStyle(.borderedProminent)
        }.padding()
    }

    private var legalGate: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.badge.gearshape").font(.system(size: 44)).foregroundStyle(.tint)
            Text("One quick step").font(.title3).bold()
            Text("Please review and accept our terms before sharing capsules.")
                .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
            Button("Review terms") { showLegal = true }.buttonStyle(.borderedProminent)
        }.padding()
    }

    // MARK: - Pick + confirm

    private var pickStep: some View {
        VStack(spacing: 18) {
            Image(systemName: "paperplane.circle.fill").font(.system(size: 48)).foregroundStyle(.tint)
            Text(album.name ?? "Capsule").font(.title3).bold()
            Text("\(AlbumManager.shared.getImageCount(for: album)) photos · end-to-end encrypted")
                .font(.subheadline).foregroundColor(.secondary)

            HStack(spacing: 4) {
                Text("@").font(.title3.bold()).foregroundColor(.secondary)
                TextField("username", text: $handle)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.title3)
                    .onSubmit(lookup)
                    .onChange(of: handle) { _ in recipient = nil; errorMessage = nil }
            }
            .padding(.vertical, 10).padding(.horizontal, 14)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal)

            if let recipient {
                confirmCard(recipient)
            } else {
                Button {
                    lookup()
                } label: {
                    Label("Find user", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(looking || ProfileManager.validate(handle).normalized == nil)
                .padding(.horizontal)
            }

            if recipient == nil && !recentRecipients.isEmpty {
                recentlySentSection
            }

            if looking { ProgressView() }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }

            Text("Your photos are encrypted on this device and can be opened only by @\(recipient?.username ?? handle).")
                .font(.footnote).foregroundColor(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
            Spacer()
        }.padding(.top, 28)
    }

    private var recentlySentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recently sent")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Tap to select")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(recentRecipients, id: \.uid) { recent in
                        Button {
                            handle = recent.username
                            lookup()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("@\(recent.username)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if let name = recent.displayName, !name.isEmpty {
                                    Text(name)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(width: 148, alignment: .leading)
                            .padding(12)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Select @\(recent.username)")
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func confirmCard(_ recipient: UserLookupResponse) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                VStack(alignment: .leading) {
                    Text("@\(recipient.username)").font(.headline)
                    if let name = recipient.displayName, !name.isEmpty {
                        Text(name)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
            }
            .padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)

            Button {
                send(to: recipient)
            } label: {
                Label(sending ? "Sending…" : "Send capsule", systemImage: "lock.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).disabled(sending).padding(.horizontal)
        }
    }

    private var sentView: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green)
            Text("Capsule sent").font(.title3).bold()
            if let recipient { Text("Delivered to @\(recipient.username)'s inbox.").foregroundColor(.secondary) }
            Text("They'll be able to accept it in the app.")
                .font(.footnote).foregroundColor(.secondary)
            Button("Done") { dismiss() }.buttonStyle(.borderedProminent).padding(.top, 8)
            Spacer()
        }.padding(.top, 32)
    }

    // MARK: - Actions

    private func lookup() {
        guard ProfileManager.validate(handle).normalized != nil else { return }
        looking = true; errorMessage = nil; recipient = nil
        Task {
            do {
                recipient = try await profile.lookup(handle)
            } catch {
                errorMessage = error.localizedDescription
            }
            looking = false
        }
    }

    private func send(to recipient: UserLookupResponse) {
        sending = true; errorMessage = nil
        Task {
            do {
                _ = try await CapsuleShareService.shared.shareCapsule(album, to: recipient)
                rememberRecipient(recipient)
                sent = true
            } catch {
                errorMessage = error.localizedDescription
            }
            sending = false
        }
    }

    private func loadRecentRecipients() {
        guard let data = UserDefaults.standard.data(forKey: recentRecipientsKey),
              let decoded = try? JSONDecoder().decode([UserLookupResponse].self, from: data) else {
            recentRecipients = []
            return
        }
        recentRecipients = Array(decoded.prefix(12))
    }

    private func rememberRecipient(_ recipient: UserLookupResponse) {
        recentRecipients.removeAll { $0.uid == recipient.uid || $0.username == recipient.username }
        recentRecipients.insert(recipient, at: 0)
        recentRecipients = Array(recentRecipients.prefix(12))
        if let data = try? JSONEncoder().encode(recentRecipients) {
            UserDefaults.standard.set(data, forKey: recentRecipientsKey)
        }
    }
}
