//
//  CapsuleImporter.swift
//  Lumistora
//
//  Writes a decrypted capsule into Core Data as a read-only "received" album,
//  reusing the existing entity graph (images + label/object/brand/scene/color
//  metadata) so received photos are searchable and shoppable without re-indexing.
//

import Foundation
import CoreData

enum CapsuleImportError: Error, LocalizedError {
    case noUser
    case senderBlocked
    case imageStorageFailed

    var errorDescription: String? {
        switch self {
        case .noUser: return "Please sign in before importing a capsule."
        case .senderBlocked: return "You have blocked this sender, so the capsule was not imported."
        case .imageStorageFailed: return "The received Story Light could not be saved completely. No partial copy was added."
        }
    }
}

struct ImportedCapsule {
    let albumId: UUID
    let name: String
    let imageCount: Int
}

final class CapsuleImporter {
    static let shared = CapsuleImporter()
    private init() {}

    private var context: NSManagedObjectContext { UserManager.shared.viewContext }

    @MainActor
    @discardableResult
    func importCapsule(_ decoded: DecodedCapsule, shareId: String) throws -> ImportedCapsule {
        guard let user = UserManager.shared.getCurrentUser() else { throw CapsuleImportError.noUser }

        let senderId = decoded.manifest.senderId
        if let senderId, ModerationService.shared.isBlocked(senderId) {
            throw CapsuleImportError.senderBlocked
        }

        // Accept/import can be retried after an interrupted UI transition. The
        // share id is the durable identity; never create a duplicate album.
        if let existing = (user.albums as? Set<AlbumEntity>)?.first(where: { $0.shareId == shareId }) {
            return ImportedCapsule(
                albumId: existing.id ?? UUID(),
                name: existing.name ?? "External Story Light",
                imageCount: (existing.images as? Set<ImageEntity>)?.count ?? 0
            )
        }

        let album = AlbumEntity(context: context)
        album.id = UUID()
        let existingNames = Set((user.albums as? Set<AlbumEntity> ?? []).compactMap(\.name))
        album.name = StoryLightNaming.uniqueExternalName(
            senderName: decoded.manifest.senderName,
            senderUsername: decoded.manifest.senderUsername,
            existingNames: existingNames
        )
        album.maxImages = max(10, Int32(decoded.manifest.images.count))
        album.origin = "received"
        album.isReadOnly = true
        album.allowsDownloads = decoded.manifest.canDownload
        album.shareId = shareId
        album.sourceAlbumId = decoded.manifest.sourceAlbumId?.lowercased()
        album.senderId = senderId
        album.senderName = decoded.manifest.senderName
        album.senderUsername = decoded.manifest.senderUsername
        album.receivedAt = Date()
        album.user = user

        var writtenPaths: [String] = []
        do {
            for (index, manifestImage) in decoded.manifest.images.enumerated() {
                guard index < decoded.imageData.count else { throw CapsuleImportError.imageStorageFailed }
                let data = decoded.imageData[index]
                let filePath = try ImageStorageManager.shared.saveImageData(data)
                writtenPaths.append(filePath)

                let imageEntity = ImageEntity(context: context)
                imageEntity.id = UUID()
                imageEntity.sourceImageId = manifestImage.id.lowercased()
                imageEntity.timestamp = Date()
                imageEntity.latitude = 0
                imageEntity.longitude = 0
                imageEntity.filePath = filePath
                imageEntity.isIndexed = true
                imageEntity.importSource = "received"
                imageEntity.width = Int32(manifestImage.width)
                imageEntity.height = Int32(manifestImage.height)
                imageEntity.searchableText = manifestImage.metadata.searchableText
                imageEntity.album = album

                attachMetadata(manifestImage.metadata, to: imageEntity)
            }

            try context.save()
            NotificationCenter.default.post(name: .storyLightRepositoryDidChange, object: album.objectID)
            return ImportedCapsule(
                albumId: album.id!,
                name: album.name ?? "External Story Light",
                imageCount: decoded.manifest.images.count
            )
        } catch {
            if album.managedObjectContext != nil { context.delete(album) }
            writtenPaths.forEach { ImageStorageManager.shared.deleteImage(at: $0) }
            throw CapsuleImportError.imageStorageFailed
        }
    }

    private func attachMetadata(_ meta: ImageMetadataPayload, to image: ImageEntity) {
        for tag in meta.labels {
            let e = LabelEntity(context: context); e.name = tag.name; e.confidence = tag.confidence; e.image = image
        }
        for tag in meta.objects {
            let e = ObjectEntity(context: context); e.name = tag.name; e.confidence = tag.confidence; e.image = image
        }
        for tag in meta.scenes {
            let e = SceneEntity(context: context); e.name = tag.name; e.confidence = tag.confidence; e.image = image
        }
        for tag in meta.colors {
            let e = ColorEntity(context: context); e.name = tag.name; e.confidence = tag.confidence; e.image = image
        }
        for brand in meta.brands {
            let e = BrandEntity(context: context)
            e.name = brand.name
            e.confidence = brand.confidence
            if let box = brand.boundingBox {
                e.boundingBoxX = box.x; e.boundingBoxY = box.y
                e.boundingBoxWidth = box.w; e.boundingBoxHeight = box.h
            }
            e.image = image
        }
    }
}
