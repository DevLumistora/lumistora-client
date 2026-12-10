import CoreData
import Foundation
import SwiftUI

struct StoryLightComment: Codable, Identifiable, Equatable {
    let id: String
    let threadId: String
    let imageId: String
    let authorUid: String
    let authorUsername: String
    let text: String
    let deleted: Bool
    let createdAt: String

    var date: Date? { Self.dateFormatter.date(from: createdAt) }
    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

struct StoryLightCommentPage: Decodable {
    let items: [StoryLightComment]
    let nextCursor: String?
    let focusedComment: StoryLightComment?
}

struct PostStoryLightComment: Encodable {
    let id: String
    let imageId: String
    let text: String
}

protocol StoryLightCommentServing {
    func list(threadId: String, imageId: String?, cursor: String?, focusId: String?) async throws -> StoryLightCommentPage
    func post(threadId: String, comment: PostStoryLightComment) async throws -> StoryLightComment
    func delete(threadId: String, commentId: String) async throws
}

struct StoryLightCommentService: StoryLightCommentServing {
    func list(threadId: String, imageId: String?, cursor: String?, focusId: String?) async throws -> StoryLightCommentPage {
        let query = [("imageId", imageId), ("cursor", cursor), ("focusId", focusId)].compactMap { key, value in
            value.map { URLQueryItem(name: key, value: $0) }
        }
        return try await BackendClient.shared.get("v1/story-lights/\(threadId)/comments", query: query)
    }

    func post(threadId: String, comment: PostStoryLightComment) async throws -> StoryLightComment {
        try await BackendClient.shared.post("v1/story-lights/\(threadId)/comments", body: comment)
    }

    func delete(threadId: String, commentId: String) async throws {
        struct Result: Decodable { let status: String }
        let _: Result = try await BackendClient.shared.delete("v1/story-lights/\(threadId)/comments/\(commentId)")
    }
}

extension AlbumEntity {
    var commentThreadID: String? {
        (isExternalStoryLight ? sourceAlbumId : id?.uuidString)?.lowercased()
    }
}

extension ImageEntity {
    var commentPhotoID: String? {
        (album?.isExternalStoryLight == true ? sourceImageId : id?.uuidString)?.lowercased()
    }
}

@MainActor
final class StoryLightCommentStore: ObservableObject {
    @Published private(set) var comments: [StoryLightComment] = []
    @Published private(set) var focusedComment: StoryLightComment?
    @Published private(set) var nextCursor: String?
    @Published private(set) var loading = false
    @Published private(set) var sending = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var unavailable = false
    @Published private(set) var error: String?
    @Published var draft = ""
    private(set) var hasOlderPages = false
    let threadId: String?
    let imageId: String?
    let focusId: String?
    private let service: any StoryLightCommentServing
    private var pendingPost: PostStoryLightComment?

    init(threadId: String?, imageId: String? = nil, focusId: String? = nil,
         service: any StoryLightCommentServing = StoryLightCommentService()) {
        self.threadId = threadId
        self.imageId = imageId
        self.focusId = focusId
        self.service = service
    }

    var canSend: Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return threadId != nil && imageId != nil && hasLoaded && !unavailable && !sending
            && !text.isEmpty && text.unicodeScalars.count <= 2000
    }

    func load(older: Bool = false, silently: Bool = false) async {
        guard let threadId, !loading, !older || nextCursor != nil else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await service.list(threadId: threadId, imageId: imageId,
                                              cursor: older ? nextCursor : nil, focusId: focusId)
            guard !Task.isCancelled else { return }
            if older {
                let ids = Set(comments.map(\.id))
                comments.append(contentsOf: page.items.filter { !ids.contains($0.id) })
                hasOlderPages = true
            } else {
                comments = page.items
                hasOlderPages = false
            }
            focusedComment = page.focusedComment
            nextCursor = page.nextCursor
            hasLoaded = true
            unavailable = false
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            if case let BackendError.http(_, _, status) = error, status == 403 || status == 404 || status == 410 {
                unavailable = true
                comments = []
                focusedComment = nil
                nextCursor = nil
            }
            if !silently || unavailable { self.error = error.localizedDescription }
        }
    }

    func send() async {
        guard canSend, let threadId, let imageId else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if pendingPost?.text != text {
            pendingPost = PostStoryLightComment(id: UUID().uuidString.lowercased(), imageId: imageId, text: text)
        }
        guard let post = pendingPost else { return }
        sending = true
        error = nil
        defer { sending = false }
        do {
            let comment = try await service.post(threadId: threadId, comment: post)
            draft = ""
            pendingPost = nil
            comments.removeAll { $0.id == comment.id }
            comments.insert(comment, at: 0)
            NotificationCenter.default.post(name: .storyLightCommentsDidChange, object: threadId)
        } catch {
            self.error = error.localizedDescription // Keep the draft + id for an idempotent retry.
        }
    }

    func delete(_ comment: StoryLightComment) async {
        guard let threadId else { return }
        do {
            try await service.delete(threadId: threadId, commentId: comment.id)
            await load()
            NotificationCenter.default.post(name: .storyLightCommentsDidChange, object: threadId)
        } catch { self.error = error.localizedDescription }
    }
}

extension Notification.Name {
    static let storyLightCommentsDidChange = Notification.Name("lumistora.storyLightCommentsDidChange")
}
