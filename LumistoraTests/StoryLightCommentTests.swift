import Foundation
import CoreData
import Testing
@testable import Lumistora

private actor CommentServiceStub: StoryLightCommentServing {
    var pages: [StoryLightCommentPage]
    var posted: [PostStoryLightComment] = []
    var failFirstPost = true

    init(pages: [StoryLightCommentPage]) { self.pages = pages }
    func list(threadId: String, imageId: String?, cursor: String?, focusId: String?) async throws -> StoryLightCommentPage {
        pages.removeFirst()
    }
    func post(threadId: String, comment: PostStoryLightComment) async throws -> StoryLightComment {
        posted.append(comment)
        if failFirstPost {
            failFirstPost = false
            throw BackendError.transport("Connection interrupted")
        }
        return StoryLightComment(id: comment.id, threadId: threadId, imageId: comment.imageId,
                                 authorUid: "me", authorUsername: "me", text: comment.text,
                                 deleted: false, createdAt: "2026-09-27T00:00:00.000Z")
    }
    func delete(threadId: String, commentId: String) async throws {}
}

@MainActor
struct StoryLightCommentTests {
    private func comment(_ id: String) -> StoryLightComment {
        StoryLightComment(id: id, threadId: "story", imageId: "photo", authorUid: "friend",
                          authorUsername: "friend", text: "A photo comment", deleted: false,
                          createdAt: "2026-09-27T00:00:00.000Z")
    }

    @Test func failedPostPreservesDraftAndReusesIdForRetry() async {
        let service = CommentServiceStub(pages: [.init(items: [], nextCursor: nil, focusedComment: nil)])
        let store = StoryLightCommentStore(threadId: "story", imageId: "photo", service: service)
        await store.load()
        store.draft = "  Lovely picture!  "
        await store.send()
        #expect(store.draft == "  Lovely picture!  ")
        #expect(store.comments.isEmpty)
        #expect(store.error != nil)
        await store.send()
        let requests = await service.posted
        #expect(requests.count == 2)
        #expect(requests[0].id == requests[1].id)
        #expect(store.comments.count == 1)
        #expect(store.comments.first?.text == "Lovely picture!")
        #expect(store.draft.isEmpty)
    }

    @Test func pagingDeduplicatesAndRetainsSelectedOlderComment() async {
        let focused = comment("older-selected")
        let service = CommentServiceStub(pages: [
            .init(items: [comment("new")], nextCursor: "page2", focusedComment: focused),
            .init(items: [comment("new"), comment("older")], nextCursor: nil, focusedComment: focused),
        ])
        let store = StoryLightCommentStore(threadId: "story", imageId: "photo", focusId: focused.id, service: service)
        await store.load()
        #expect(store.focusedComment?.id == focused.id)
        await store.load(older: true)
        #expect(store.comments.map(\.id) == ["new", "older"])
        #expect(store.nextCursor == nil)
        #expect(store.hasOlderPages)
    }

    @Test func composerRequiresPhotoAndRejectsBlankOrOversizeText() async {
        let service = CommentServiceStub(pages: [.init(items: [], nextCursor: nil, focusedComment: nil)])
        let store = StoryLightCommentStore(threadId: "story", imageId: "photo", service: service)
        store.draft = "Hello"
        #expect(!store.canSend)
        await store.load()
        #expect(store.canSend)
        store.draft = " \n "
        #expect(!store.canSend)
        store.draft = String(repeating: "🙂", count: 2000)
        #expect(store.canSend)
        store.draft.append("!")
        #expect(!store.canSend)
    }

    @Test func receivedPhotoUsesSourceIdentityAndModelMigratesFromDownloadsVersion() throws {
        let url = try #require(Bundle.main.url(forResource: "Lumistora", withExtension: "momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: url))
        let old = try #require(NSManagedObjectModel(contentsOf: url.appendingPathComponent("LumistoraDownloads.mom")))
        _ = try NSMappingModel.inferredMappingModel(forSourceModel: old, destinationModel: model)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let album = AlbumEntity(context: context)
        album.id = UUID()
        album.origin = "received"
        album.sourceAlbumId = "source-folder"
        let photo = ImageEntity(context: context)
        photo.id = UUID()
        photo.sourceImageId = "source-photo"
        photo.album = album
        #expect(album.commentThreadID == "source-folder")
        #expect(photo.commentPhotoID == "source-photo")
        #expect(photo.commentPhotoID != photo.id?.uuidString.lowercased())
        album.sourceAlbumId = nil
        #expect(album.commentThreadID == nil)
    }
}
