import Foundation
import CoreData
import UIKit

final class IndexingQueue: ObservableObject {
    static let shared = IndexingQueue()

    @Published private(set) var isIndexing = false
    @Published private(set) var indexingProgress: Double = 0
    @Published private(set) var currentIndexingImageId: UUID?
    @Published private(set) var indexingAlbumIDs: Set<NSManagedObjectID> = []

    private struct Item {
        let imageID: UUID
        let albumID: NSManagedObjectID
        let filePath: String
    }

    private var queue: [Item] = []
    private var pendingCountByAlbum: [NSManagedObjectID: Int] = [:]
    private var isProcessing = false
    private var generation: UInt = 0

    private init() {}

    func isIndexing(_ album: AlbumEntity) -> Bool {
        indexingAlbumIDs.contains(album.objectID)
    }

    func addImage(_ imageEntity: ImageEntity) {
        guard !imageEntity.isIndexed,
              let imageID = imageEntity.id,
              let albumID = imageEntity.album?.objectID,
              let filePath = imageEntity.filePath else { return }

        queue.append(Item(imageID: imageID, albumID: albumID, filePath: filePath))
        pendingCountByAlbum[albumID, default: 0] += 1
        indexingAlbumIDs.insert(albumID)
        processQueue()
    }

    /// Invalidates queued and in-flight callbacks before account data is erased.
    /// An analyzer that finishes after this call is ignored and cannot recreate
    /// metadata in the freshly reset repository.
    func resetForLocalDataWipe() {
        generation &+= 1
        queue.removeAll()
        pendingCountByAlbum.removeAll()
        indexingAlbumIDs.removeAll()
        isProcessing = false
        isIndexing = false
        indexingProgress = 0
        currentIndexingImageId = nil
    }

    private func processQueue() {
        guard !isProcessing else { return }
        guard !queue.isEmpty else {
            isIndexing = false
            indexingProgress = 0
            currentIndexingImageId = nil
            return
        }

        isProcessing = true
        isIndexing = true
        let item = queue.removeFirst()
        let itemGeneration = generation
        currentIndexingImageId = item.imageID
        indexingProgress = 0.1

        guard let image = ImageStorageManager.shared.loadImage(from: item.filePath) else {
            AppLog.error("Failed to load image for indexing: \(item.imageID.uuidString)", .indexing)
            finish(item, generation: itemGeneration)
            return
        }

        indexingProgress = 0.3
        ImageAnalyzer.shared.analyzeImage(image) { [weak self] metadata in
            DispatchQueue.main.async {
                self?.apply(metadata, to: item, generation: itemGeneration)
            }
        }
    }

    private func apply(_ metadata: ImageMetadata, to item: Item, generation itemGeneration: UInt) {
        guard generation == itemGeneration else { return }
        indexingProgress = 0.7

        let context = UserManager.shared.viewContext
        let fetchRequest: NSFetchRequest<ImageEntity> = ImageEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", item.imageID as CVarArg)

        guard let savedImage = try? context.fetch(fetchRequest).first else {
            finish(item, generation: itemGeneration)
            return
        }

        savedImage.searchableText = metadata.searchableText
        savedImage.isIndexed = true

        metadata.labels.forEach { label in
            let entity = LabelEntity(context: context)
            entity.name = label.name
            entity.confidence = label.confidence
            entity.image = savedImage
        }
        metadata.colors.forEach { color in
            let entity = ColorEntity(context: context)
            entity.name = color.name
            entity.confidence = color.confidence
            entity.image = savedImage
        }
        metadata.objects.forEach { object in
            let entity = ObjectEntity(context: context)
            entity.name = object.name
            entity.confidence = object.confidence
            entity.image = savedImage
        }
        metadata.scenes.forEach { scene in
            let entity = SceneEntity(context: context)
            entity.name = scene.name
            entity.confidence = scene.confidence
            entity.image = savedImage
        }
        metadata.faces.forEach { face in
            let entity = FaceEntity(context: context)
            entity.faceType = face.name
            entity.confidence = face.confidence
            entity.image = savedImage
        }
        metadata.brands.forEach { brand in
            let entity = BrandEntity(context: context)
            entity.name = brand.brandName
            entity.confidence = brand.confidence
            if let box = brand.boundingBox {
                entity.boundingBoxX = box.origin.x
                entity.boundingBoxY = box.origin.y
                entity.boundingBoxWidth = box.size.width
                entity.boundingBoxHeight = box.size.height
            }
            entity.image = savedImage
        }

        do {
            try context.save()
            indexingProgress = 1
            AppLog.debug("Image indexed successfully: \(item.imageID.uuidString)", .indexing)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.finish(item, generation: itemGeneration)
            }
        } catch {
            AppLog.error("Failed to save indexed metadata: \(error)", .indexing)
            context.rollback()
            finish(item, generation: itemGeneration)
        }
    }

    private func finish(_ item: Item, generation itemGeneration: UInt) {
        guard generation == itemGeneration else { return }

        let remaining = max(0, (pendingCountByAlbum[item.albumID] ?? 1) - 1)
        if remaining == 0 {
            pendingCountByAlbum.removeValue(forKey: item.albumID)
            indexingAlbumIDs.remove(item.albumID)
        } else {
            pendingCountByAlbum[item.albumID] = remaining
        }

        isProcessing = false
        processQueue()
    }
}
