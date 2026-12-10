import FirebaseAuth
import ImageIO
import SwiftUI

struct StoryLightCommentDestination: Identifiable {
    let comment: StoryLightComment
    var id: String { comment.id }
}

private struct CommentRow: View {
    let comment: StoryLightComment
    var photoLabel: String? = nil
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("@\(comment.authorUsername)")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                if let date = comment.date {
                    Text(date, style: .relative)
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let photoLabel {
                Label(photoLabel, systemImage: "photo")
                    .font(.caption).foregroundStyle(.blue)
            }
            Text(verbatim: comment.text)
                .font(.subheadline)
                .foregroundStyle(comment.deleted ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(highlighted ? Color.accentColor.opacity(0.1) : Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(highlighted ? Color.accentColor.opacity(0.4) : .clear))
    }
}

struct StoryLightFolderComments: View {
    let album: AlbumEntity
    let images: [ImageEntity]
    var isVisible = true
    let onOpen: (StoryLightComment) -> Void
    @StateObject private var store: StoryLightCommentStore
    @State private var expanded = true
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var panelHeight: CGFloat = 190

    init(album: AlbumEntity, images: [ImageEntity], isVisible: Bool = true, onOpen: @escaping (StoryLightComment) -> Void) {
        self.album = album
        self.images = images
        self.isVisible = isVisible
        self.onOpen = onOpen
        _store = StateObject(wrappedValue: StoryLightCommentStore(threadId: album.commentThreadID))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack {
                    Label("Photo comments", systemImage: "bubble.left.and.bubble.right")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Collapse comments" : "Expand comments")

            if expanded {
                Text("One conversation with everyone who received this Story Light.")
                    .font(.caption).foregroundStyle(.secondary)
                if store.threadId == nil || store.unavailable {
                    Text(album.isExternalStoryLight
                         ? "Comments aren’t available for this share. The sender may need to share it again using the latest app."
                         : "Share this Story Light to start commenting together. Open a photo to add a comment.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            if store.comments.isEmpty && !store.loading && store.error == nil {
                                Text("No comments yet. Open a photo to start the conversation.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                            }
                            ForEach(store.comments) { comment in
                                Button { onOpen(comment) } label: {
                                    CommentRow(comment: comment, photoLabel: photoLabel(comment.imageId))
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Open this photo and its comments")
                            }
                            if let error = store.error {
                                Text(error).font(.caption).foregroundStyle(.secondary)
                                Button("Retry") { Task { await store.load() } }
                            }
                            if store.loading { ProgressView().padding(6) }
                            if store.nextCursor != nil {
                                Button("Load earlier comments") { Task { await store.load(older: true) } }
                                    .font(.footnote).disabled(store.loading)
                            }
                        }
                    }
                    .frame(maxHeight: min(panelHeight, 260))
                    .refreshable { await store.load() }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .task(id: "\(isVisible)-\(expanded)-\(scenePhase)") {
            guard isVisible, expanded, scenePhase == .active else { return }
            await store.load()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                if !store.hasOlderPages && !store.unavailable { await store.load(silently: true) }
            }
        }
    }

    private func photoLabel(_ id: String) -> String {
        guard let index = images.firstIndex(where: { $0.commentPhotoID == id }) else { return "Photo not on this device" }
        return "Photo \(index + 1) · View conversation"
    }
}

struct PhotoCommentsView: View {
    let album: AlbumEntity
    let image: ImageEntity?
    @StateObject private var store: StoryLightCommentStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var preview: UIImage?
    @State private var previewFinished = false
    @State private var report: StoryLightComment?
    @State private var deletion: StoryLightComment?
    @FocusState private var composing: Bool

    init(album: AlbumEntity, image: ImageEntity?, imageId: String?, focusCommentId: String? = nil,
         service: any StoryLightCommentServing = StoryLightCommentService()) {
        self.album = album
        self.image = image
        _store = StateObject(wrappedValue: StoryLightCommentStore(
            threadId: album.commentThreadID, imageId: imageId, focusId: focusCommentId, service: service))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    photoPreview
                        .frame(height: min(260, max(80, geometry.size.height * (composing ? 0.23 : 0.34))))
                        .padding(.horizontal, 12).padding(.bottom, 8)
                    commentList
                }
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .navigationTitle("Photo comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await store.load() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh comments").disabled(store.loading)
                }
            }
            .sheet(item: $report) { comment in
                ReportSheet(shareId: album.shareId, senderId: comment.authorUid, senderName: nil,
                            senderUsername: comment.authorUsername, commentId: comment.id)
            }
            .confirmationDialog("Delete this comment?", isPresented: Binding(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), titleVisibility: .visible) {
                Button("Delete comment", role: .destructive) {
                    if let comment = deletion { Task { await store.delete(comment) } }
                    deletion = nil
                }
            }
            .task(id: image?.filePath) {
                previewFinished = false
                let path = image?.filePath
                preview = await Task.detached(priority: .userInitiated) {
                    guard let path, let data = ImageStorageManager.shared.loadImageData(from: path),
                          let source = CGImageSourceCreateWithData(data as CFData, nil),
                          let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 1200
                          ] as CFDictionary) else { return nil as UIImage? }
                    return UIImage(cgImage: cg)
                }.value
                previewFinished = true
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await store.load()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    if !store.hasOlderPages && !composing && !store.sending && !store.unavailable {
                        await store.load(silently: true)
                    }
                }
            }
        }
    }

    private var photoPreview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color.black)
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .accessibilityLabel("Photo for this conversation")
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "photo")
                    Text(image == nil || previewFinished ? "This photo isn’t on this device" : "Loading photo…").font(.caption)
                }.foregroundStyle(.white.opacity(0.8))
            }
        }.clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var commentList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text("Visible to the sender and everyone who receives this Story Light.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let focused = store.focusedComment, !store.comments.contains(where: { $0.id == focused.id }) {
                        Text("Selected comment").font(.caption.weight(.semibold))
                        commentRow(focused)
                        Text("Latest comments").font(.caption.weight(.semibold)).padding(.top, 6)
                    }
                    ForEach(store.comments) { comment in commentRow(comment) }
                    if store.hasLoaded && !store.unavailable && store.comments.isEmpty && store.focusedComment == nil && !store.loading && store.error == nil {
                        Text("No comments yet. Be the first to comment on this photo.")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 18)
                    }
                    if store.threadId == nil || store.unavailable {
                        Text(album.isExternalStoryLight
                             ? "Comments are unavailable for this share."
                             : "Share this Story Light first to start a conversation.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let error = store.error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("Retry loading") { Task { await store.load() } }
                    }
                    if store.loading { ProgressView().frame(maxWidth: .infinity) }
                    if store.nextCursor != nil {
                        Button("Load earlier comments") { Task { await store.load(older: true) } }
                            .font(.subheadline).disabled(store.loading).frame(maxWidth: .infinity).padding(8)
                    }
                }.padding(.horizontal, 16).padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.load() }
            .onChange(of: store.hasLoaded) { _, loaded in
                if loaded, let focus = store.focusId {
                    withAnimation { proxy.scrollTo(focus, anchor: .top) }
                }
            }
        }
    }

    private func commentRow(_ comment: StoryLightComment) -> some View {
        CommentRow(comment: comment, highlighted: comment.id == store.focusId)
            .id(comment.id)
            .accessibilityHint("Touch and hold for comment actions")
            .contextMenu {
                if !comment.deleted {
                    if comment.authorUid == Auth.auth().currentUser?.uid || !album.isExternalStoryLight {
                        Button("Delete comment", systemImage: "trash", role: .destructive) { deletion = comment }
                    }
                    if comment.authorUid != Auth.auth().currentUser?.uid {
                        Button("Report comment", systemImage: "flag") { report = comment }
                        Button("Block @\(comment.authorUsername)", systemImage: "hand.raised", role: .destructive) {
                            ModerationService.shared.block(senderId: comment.authorUid, senderName: nil, senderUsername: comment.authorUsername)
                            Task { await store.load() }
                        }
                    }
                }
            }
    }

    private var composer: some View {
        VStack(spacing: 5) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Comment on this photo…", text: $store.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.body)
                    .padding(11)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    .focused($composing)
                    .disabled(store.sending || store.unavailable || store.threadId == nil)
                Button {
                    composing = false
                    Task { await store.send() }
                } label: {
                    Group {
                        if store.sending { ProgressView().tint(.white) }
                        else { Image(systemName: "arrow.up").font(.headline) }
                    }
                    .frame(width: 44, height: 44)
                    .foregroundStyle(.white)
                    .background(store.canSend ? Color.accentColor : Color.gray.opacity(0.4), in: Circle())
                }
                .disabled(!store.canSend)
                .accessibilityLabel(store.sending ? "Sending comment" : "Send comment")
            }
            if store.draft.unicodeScalars.count > 1800 {
                Text("\(store.draft.unicodeScalars.count) / 2,000 characters")
                    .font(.caption2)
                    .foregroundStyle(store.draft.unicodeScalars.count > 2000 ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
    }
}
