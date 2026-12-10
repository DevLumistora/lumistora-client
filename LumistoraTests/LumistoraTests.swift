//
//  LumistoraTests.swift
//  LumistoraTests
//

import Foundation
import CoreData
import Testing
@testable import Lumistora

// MARK: - Phone authentication input

struct PhoneNumberInputTests {

    @Test func normalizesFormattedIndianNumber() {
        #expect(PhoneNumberInput.normalizedE164("+91 98765-43210") == "+919876543210")
    }

    @Test func convertsInternationalDialPrefix() {
        #expect(PhoneNumberInput.normalizedE164("0091 98765 43210") == "+919876543210")
    }

    @Test func rejectsNumberWithoutCountryPrefix() {
        #expect(PhoneNumberInput.normalizedE164("9876543210") == nil)
    }
}

struct InstallationLifecycleTests {

    @Test func clearsPersistedCredentialsForFreshContainer() {
        #expect(InstallationLifecycle.shouldClearRestoredCredentials(
            hasInstallationMarker: false,
            hasExistingLocalStore: false
        ))
    }

    @Test func preservesSessionOnNormalLaunchAndLegacyUpgrade() {
        #expect(!InstallationLifecycle.shouldClearRestoredCredentials(
            hasInstallationMarker: true,
            hasExistingLocalStore: true
        ))
        #expect(!InstallationLifecycle.shouldClearRestoredCredentials(
            hasInstallationMarker: false,
            hasExistingLocalStore: true
        ))
    }
}

// MARK: - Story Light identity and received naming

struct StoryLightNamingTests {

    @Test func recognizesLegacyOwnedSlotsWithoutUsingThemAsDisplayNames() {
        #expect(StoryLightNaming.ownedSlot(for: "Album 1") == 1)
        #expect(StoryLightNaming.ownedSlot(for: "Capsule 2") == 2)
        #expect(StoryLightNaming.first == "Story Light 1")
        #expect(StoryLightNaming.second == "Story Light 2")
    }

    @Test func attributesReceivedStoryToSenderInsteadOfSourceSlot() {
        let name = StoryLightNaming.uniqueExternalName(
            senderName: "Raj",
            senderUsername: "raj_01",
            existingNames: [StoryLightNaming.first, StoryLightNaming.second]
        )

        #expect(name == "Raj’s Story Light")
    }

    @Test func generatesStableUniqueNamesForRepeatedShares() {
        let existing: Set<String> = [
            "Raj’s Story Light",
            "Raj’s Story Light 2",
            "Raj’s Story Light 3"
        ]

        #expect(StoryLightNaming.uniqueExternalName(
            senderName: nil,
            senderUsername: "@raj",
            existingNames: existing
        ) == "Raj’s Story Light 4")
    }
}

@MainActor
struct UserIdentityMergeTests {

    @Test func keepsAnonymousPhotoWhenReturningPhoneAccountAlreadyExists() async throws {
        let modelURL = try #require(Bundle.main.url(forResource: "Lumistora", withExtension: "momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: modelURL))
        let container = NSPersistentContainer(name: "Lumistora", managedObjectModel: model)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            container.loadPersistentStores { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: ()) }
            }
        }

        let context = container.viewContext
        let anonymous = UserEntity(context: context)
        anonymous.id = UUID()
        anonymous.firebaseUID = "temporary-anonymous-uid"
        anonymous.maxImagesPerAlbum = 10

        let temporaryFolder = AlbumEntity(context: context)
        temporaryFolder.id = UUID()
        temporaryFolder.name = StoryLightNaming.first
        temporaryFolder.ownedSlot = 1
        temporaryFolder.origin = "owned"
        temporaryFolder.maxImages = 10
        temporaryFolder.user = anonymous

        let justCaptured = ImageEntity(context: context)
        justCaptured.id = UUID()
        justCaptured.timestamp = Date()
        justCaptured.filePath = "new-photo.jpg"
        justCaptured.album = temporaryFolder

        let returning = UserEntity(context: context)
        returning.id = UUID()
        returning.firebaseUID = "verified-phone-uid"
        returning.maxImagesPerAlbum = 10

        let existingFolder = AlbumEntity(context: context)
        existingFolder.id = UUID()
        existingFolder.name = StoryLightNaming.first
        existingFolder.ownedSlot = 1
        existingFolder.origin = "owned"
        existingFolder.maxImages = 10
        existingFolder.user = returning

        try context.save()
        UserManager.shared.mergeLocalUser(anonymous, into: returning, context: context)

        let users = try context.fetch(UserEntity.fetchRequest())
        #expect(users.count == 1)
        #expect(users.first?.objectID == returning.objectID)
        #expect(justCaptured.album?.objectID == existingFolder.objectID)
        #expect(justCaptured.album?.user?.objectID == returning.objectID)
    }
}

// MARK: - Voice search fallback

struct LocalSearchIntentParserTests {

    @Test func removesVoiceCommandFillerAndKeepsSearchTerms() throws {
        let response = try LocalSearchIntentParser.parse(
            "Please show me photos of Nike shoes at the beach"
        )

        #expect(response.searchQuery == "Nike shoes at beach")
        #expect(response.searchIntent.searchableTerms.contains("Nike shoes at beach"))
        #expect(response.assistantMessage.contains("Nike shoes at beach"))
    }

    @Test func keepsUsefulColorAndObjectTerms() throws {
        let response = try LocalSearchIntentParser.parse("find my red vintage car pictures")

        #expect(response.searchQuery == "red vintage car")
    }

    @Test func rejectsEmptyTranscript() {
        #expect(throws: VoiceSearchError.emptyTranscript) {
            try LocalSearchIntentParser.parse("   ")
        }
    }

    @Test func rateLimitedProxyFallsBackToLocalIntent() async throws {
        let session = makeMockSession { request in
            let url = try #require(request.url)
            let response = HTTPURLResponse(
                url: url,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "60"]
            )!
            let body = #"{"error":"quota exhausted"}"#.data(using: .utf8)!
            return (response, body)
        }

        let service = GeminiSearchIntentService(
            session: session,
            proxyURL: URL(string: "https://example.com/gemini")!,
            requestAuthorizer: { $0 }
        )

        let response = try await service.parseSearchIntent(
            from: "find photos of blue bicycles"
        )

        #expect(response.searchQuery == "blue bicycles")
        #expect(response.assistantMessage.contains("blue bicycles"))
    }
}

// MARK: - Test helpers

private final class MockURLProtocol: URLProtocol {
    private nonisolated(unsafe) static var handlers: [String: (URLRequest) throws -> (HTTPURLResponse, Data)] = [:]
    private static let lock = NSLock()
    private static let handlerHeader = "X-Lumistora-Test-Handler"

    static func register(_ handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)) -> String {
        let id = UUID().uuidString
        lock.lock()
        handlers[id] = handler
        lock.unlock()
        return id
    }

    private static func handler(for request: URLRequest) -> ((URLRequest) throws -> (HTTPURLResponse, Data))? {
        guard let id = request.value(forHTTPHeaderField: handlerHeader) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return handlers[id]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSession(
    handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)
) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    config.httpAdditionalHeaders = ["X-Lumistora-Test-Handler": MockURLProtocol.register(handler)]
    return URLSession(configuration: config)
}
