import CoreData
import Foundation
import Testing
@testable import Lumistora

struct StoryLightManifestPermissionTests {
    @Test(arguments: [true, false])
    func bundleRetainsPermission(_ allowed: Bool) throws {
        let manifest = CapsuleManifest(capsuleName: "Trip", createdAt: Date(), images: [], allowsDownloads: allowed)
        let data = try CapsuleBundle.encode(manifest: manifest, images: [])
        let decoded = try CapsuleBundle.decode(data)
        #expect(decoded.manifest.canDownload == allowed)
    }

    @Test func legacyManifestDoesNotGrantDownloads() throws {
        let json = Data(#"{"schemaVersion":2,"capsuleName":"Legacy","createdAt":"2026-01-01T00:00:00Z","images":[]}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(CapsuleManifest.self, from: json)
        #expect(!manifest.canDownload)
    }
}

@MainActor
struct StoryLightDownloadPermissionTests {
    private func makeContainer() async throws -> NSPersistentContainer {
        let modelURL = try #require(Bundle.main.url(forResource: "Lumistora", withExtension: "momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: modelURL))
        let container = NSPersistentContainer(name: "Lumistora", managedObjectModel: model)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            container.loadPersistentStores { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        return container
    }

    @Test func ownedPhotosRemainDownloadableAndReceivedRequiresOptIn() async throws {
        let container = try await makeContainer()
        let album = AlbumEntity(context: container.viewContext)
        album.origin = "owned"
        #expect(album.canDownloadPhotos)
        album.origin = "received"
        album.isReadOnly = true
        #expect(!album.canDownloadPhotos)
        album.allowsDownloads = true
        try container.viewContext.save()
        let id = album.objectID
        container.viewContext.reset()
        let reloaded = try #require(container.viewContext.existingObject(with: id) as? AlbumEntity)
        #expect(reloaded.canDownloadPhotos)
        #expect(reloaded.isReadOnly)
    }

    @Test func exporterRejectsReadOnlyBeforeReadingPhotosOrAskingForAccess() async throws {
        let container = try await makeContainer()
        let album = AlbumEntity(context: container.viewContext)
        album.origin = "received"
        do {
            _ = try await PhotoLibraryExporter.export(album)
            Issue.record("A read-only Story Light must reject export")
        } catch PhotoLibraryExportError.downloadsNotAllowed {
            // This must take precedence over even an empty folder or Photos access.
        }
    }

    @Test func existingModelSupportsLightweightPermissionMigration() throws {
        let url = try #require(Bundle.main.url(forResource: "Lumistora", withExtension: "momd"))
        let oldModel = try #require(NSManagedObjectModel(contentsOf: url.appendingPathComponent("Lumistora.mom")))
        let newModel = try #require(NSManagedObjectModel(contentsOf: url))
        let mapping = try NSMappingModel.inferredMappingModel(forSourceModel: oldModel, destinationModel: newModel)
        #expect(!mapping.entityMappings.isEmpty)
        let attribute = try #require(newModel.entitiesByName["AlbumEntity"]?.attributesByName["allowsDownloads"])
        #expect((attribute.defaultValue as? NSNumber)?.boolValue == false)
    }
}
