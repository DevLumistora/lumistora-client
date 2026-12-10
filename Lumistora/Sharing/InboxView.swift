//
//  InboxView.swift
//  Lumistora
//
//  The in-app inbox of capsules other users have sent to your @username. You
//  preview the sender first and can accept, decline, report, or block BEFORE any
//  content is imported — the UGC safety gate required by App Store Guideline 1.2.
//

import SwiftUI

struct StoryLightDownloadBadge: View {
    let allowsDownloads: Bool

    var body: some View {
        Label(allowsDownloads ? "Downloadable · Comments on" : "Downloads off · Comments on",
              systemImage: allowsDownloads ? "arrow.down.circle" : "lock")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(allowsDownloads ? "Downloads allowed. Comments allowed." : "Downloads disabled. Comments allowed.")
    }
}

struct InboxView: View {
    var initialShareId: String? = nil
    var onInboxChanged: () -> Void = {}

    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var profile = ProfileManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var items: [InboxItem] = []
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var selected: InboxItem?
    @State private var showSetup = false
    @State private var didOpenInitialShare = false

    private var ready: Bool { auth.hasDurableIdentity && profile.hasUsername }

    var body: some View {
        NavigationStack {
            Group {
                if !ready {
                    setupGate
                } else if items.isEmpty && !loading {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(loading || !ready)
                }
            }
            .task { if ready { await load() } }
            .sheet(item: $selected) { item in
                InboxItemView(item: item, onFinished: {
                    Task {
                        await load()
                        onInboxChanged()
                    }
                })
                    .environmentObject(auth)
            }
            .sheet(isPresented: $showSetup) { IdentitySetupView() }
        }
    }

    private var list: some View {
        List {
            if let errorMessage {
                Text(errorMessage).foregroundColor(.red).font(.footnote)
            }
            ForEach(items) { item in
                Button { selected = item } label: { row(item) }
            }
        }
        .refreshable { await load() }
        .overlay {
            if loading && items.isEmpty {
                StoryLightLoadingIndicator(size: 40)
            }
        }
    }

    private func row(_ item: InboxItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill").foregroundStyle(.tint).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(StoryLightNaming.externalBaseName(
                    senderName: nil,
                    senderUsername: item.senderUsername
                ))
                .font(.headline)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                Text("from @\(item.senderUsername ?? "someone") · \(item.itemCount ?? 0) photos")
                    .font(.caption).foregroundColor(.secondary)
                StoryLightDownloadBadge(allowsDownloads: item.allowsDownloads == true)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
        }
        .contentShape(Rectangle())
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray").font(.system(size: 46)).foregroundColor(.secondary)
            Text("No capsules yet").font(.headline)
            Text("When a friend shares a capsule with @\(profile.username ?? "you"), it lands here.")
                .font(.subheadline).foregroundColor(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
        }.padding()
    }

    private var setupGate: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 46)).foregroundStyle(.tint)
            Text("Set up your inbox").font(.title3).bold()
            Text("Verify your phone and pick a username so friends can send you capsules.")
                .font(.subheadline).foregroundColor(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
            Button("Get started") { showSetup = true }.buttonStyle(.borderedProminent)
        }.padding()
    }

    private func load() async {
        loading = true; errorMessage = nil
        do {
            items = try await CapsuleShareService.shared.inbox()
            if !didOpenInitialShare,
               let initialShareId,
               let initial = items.first(where: { $0.shareId == initialShareId }) {
                didOpenInitialShare = true
                selected = initial
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        loading = false
    }
}

// MARK: - Single inbox item

private struct InboxItemView: View {
    let item: InboxItem
    var onFinished: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    private enum Step { case summary, opening, preview(DecodedCapsule), imported(ImportedCapsule) }
    @State private var step: Step = .summary
    @State private var working = false
    @State private var errorMessage: String?
    @State private var showReport = false
    @State private var legalAccepted = LegalAcceptance.hasAccepted
    @State private var showLegal = false

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .summary: summaryView
                case .opening: openingView
                case .preview(let decoded): previewView(decoded)
                case .imported(let imported): importedView(imported)
                }
            }
            .navigationTitle("Received capsule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { finish() } } }
            .sheet(isPresented: $showReport) {
                ReportSheet(shareId: item.shareId, senderId: item.senderUid,
                            senderName: nil, senderUsername: item.senderUsername)
            }
            .sheet(isPresented: $showLegal) {
                LegalGateView(onAccept: { showLegal = false; legalAccepted = true },
                              onCancel: { showLegal = false })
            }
        }
    }

    // MARK: Steps

    private var summaryView: some View {
        VStack(spacing: 16) {
            Image(systemName: "shippingbox.fill").font(.system(size: 52)).foregroundStyle(.tint)
            Text(StoryLightNaming.externalBaseName(
                senderName: nil,
                senderUsername: item.senderUsername
            )).font(.title3).bold()
            Text("\(item.itemCount ?? 0) photos").foregroundColor(.secondary)
            Text("Shared by @\(item.senderUsername ?? "someone")")
                .font(.footnote).foregroundColor(.secondary)
            StoryLightDownloadBadge(allowsDownloads: item.allowsDownloads == true)

            if item.discussionId != nil {
                Text("Photo comments are shared with the sender and everyone who receives this Story Light, including future recipients.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }

            Button {
                if legalAccepted { open() } else { showLegal = true }
            } label: {
                Label("Accept & open", systemImage: "tray.and.arrow.down.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).padding(.horizontal)

            Button(role: .destructive) { decline() } label: {
                Label("Decline", systemImage: "xmark.bin").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).padding(.horizontal)

            HStack(spacing: 24) {
                Button(role: .destructive) { showReport = true } label: { Label("Report", systemImage: "flag") }
                Button(role: .destructive) { block() } label: { Label("Block sender", systemImage: "hand.raised") }
            }
            .font(.footnote).padding(.top, 4)

            Text("You can act on the sender before opening anything.")
                .font(.caption2).foregroundColor(.secondary)

            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
            Spacer()
        }.padding(.top, 28)
    }

    private var openingView: some View {
        VStack(spacing: 16) {
            StoryLightLoadingIndicator(size: 40)
            Text("Opening capsule securely…").foregroundColor(.secondary)
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding()
                Button("Back") { step = .summary }
            }
        }.padding()
    }

    private func previewView(_ decoded: DecodedCapsule) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 52)).foregroundStyle(.green)
            Text(StoryLightNaming.externalBaseName(
                senderName: decoded.manifest.senderName,
                senderUsername: decoded.manifest.senderUsername
            )).font(.title3).bold()
            Text("\(decoded.manifest.images.count) photos").foregroundColor(.secondary)
            StoryLightDownloadBadge(allowsDownloads: decoded.manifest.canDownload)
            Text(decoded.manifest.canDownload
                 ? "The sender allows you to save these photos to Photos."
                 : "You can view these photos in Lumistora. The sender hasn’t allowed downloads.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)

            Button { addToLibrary(decoded) } label: {
                Label("Add to my Story Lights", systemImage: "tray.and.arrow.down.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).padding(.horizontal)

            HStack(spacing: 24) {
                Button(role: .destructive) { showReport = true } label: { Label("Report", systemImage: "flag") }
                Button(role: .destructive) { block() } label: { Label("Block sender", systemImage: "hand.raised") }
            }
            .font(.footnote)

            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
            Spacer()
        }.padding(.top, 28)
    }

    private func importedView(_ imported: ImportedCapsule) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green)
            Text("Added to your Story Lights").font(.title3).bold()
            Text("“\(imported.name)” · \(imported.imageCount) photos").foregroundColor(.secondary)
            Text("Tap any item in a received photo to shop it.")
                .font(.footnote).foregroundColor(.secondary)
            Button("Done") { finish(openRepository: true) }
                .buttonStyle(.borderedProminent)
                .padding(.top, 8)
            Spacer()
        }.padding(.top, 28)
    }

    // MARK: Actions

    private func open() {
        step = .opening; errorMessage = nil
        Task {
            do {
                let decoded = try await CapsuleShareService.shared.accept(item)
                step = .preview(decoded)
            } catch {
                errorMessage = error.localizedDescription
                step = .opening
            }
        }
    }

    private func addToLibrary(_ decoded: DecodedCapsule) {
        do {
            let imported = try CapsuleImporter.shared.importCapsule(decoded, shareId: item.shareId)
            step = .imported(imported)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func decline() {
        working = true; errorMessage = nil
        Task {
            try? await CapsuleShareService.shared.decline(item)
            finish()
        }
    }

    private func block() {
        ModerationService.shared.block(senderId: item.senderUid ?? "",
                                       senderName: nil, senderUsername: item.senderUsername)
        Task { try? await CapsuleShareService.shared.decline(item); finish() }
    }

    private func finish(openRepository: Bool = false) {
        onFinished()
        dismiss()

        guard openRepository else { return }
        // Let both nested inbox sheets finish dismissing before switching the
        // root content. Pending Story Lights now announce before the user opens
        // them, rather than only after they have accepted and imported one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            NotificationCenter.default.post(name: .openStoryLightRepository, object: nil)
        }
    }
}
