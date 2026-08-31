import Foundation
import CoreData
import UIKit

enum StoryLightNaming {
    static let first = "Story Light 1"
    static let second = "Story Light 2"

    private static let firstLegacyNames: Set<String> = ["Album 1", "Capsule 1", first]
    private static let secondLegacyNames: Set<String> = ["Album 2", "Capsule 2", second]

    static func ownedSlot(for name: String?) -> Int? {
        guard let name else { return nil }
        if firstLegacyNames.contains(name) { return 1 }
        if secondLegacyNames.contains(name) { return 2 }
        return nil
    }

    static func senderDisplayName(senderName: String?, senderUsername: String?) -> String? {
        if let senderName {
            let trimmed = senderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }

        if let senderUsername {
            let trimmed = senderUsername
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            if !trimmed.isEmpty {
                return trimmed.prefix(1).uppercased() + String(trimmed.dropFirst())
            }
        }
        return nil
    }

    static func externalBaseName(senderName: String?, senderUsername: String?) -> String {
        guard let sender = senderDisplayName(senderName: senderName, senderUsername: senderUsername) else {
            return "Shared Story Light"
        }
        return "\(sender)’s Story Light"
    }

    static func uniqueExternalName(
        senderName: String?,
        senderUsername: String?,
        existingNames: Set<String>
    ) -> String {
        let base = externalBaseName(senderName: senderName, senderUsername: senderUsername)
        guard existingNames.contains(base) else { return base }

        var suffix = 2
        while existingNames.contains("\(base) \(suffix)") {
            suffix += 1
        }
        return "\(base) \(suffix)"
    }

    static func isUniqueExternalName(
        _ name: String?,
        senderName: String?,
        senderUsername: String?
    ) -> Bool {
        guard let name else { return false }
        let base = externalBaseName(senderName: senderName, senderUsername: senderUsername)
        if name == base { return true }
        guard name.hasPrefix(base + " ") else { return false }
        return Int(name.dropFirst(base.count + 1)).map { $0 >= 2 } ?? false
    }
}

extension AlbumEntity {
    var isExternalStoryLight: Bool {
        origin == "received"
            || isReadOnly
            || !(shareId ?? "").isEmpty
            || receivedAt != nil
    }

    var ownedStoryLightSlot: Int? {
        guard !isExternalStoryLight else { return nil }
        return StoryLightNaming.ownedSlot(for: name)
    }

    var isProtectedStoryLight: Bool { ownedStoryLightSlot != nil }
}

extension Notification.Name {
    static let storyLightRepositoryDidChange = Notification.Name("lumistora.storyLightRepositoryDidChange")
}

class AlbumManager {
    static let shared = AlbumManager()

    private init() {}

    var viewContext: NSManagedObjectContext {
        UserManager.shared.viewContext
    }

    func getAlbums(for user: UserEntity) -> [AlbumEntity] {
        guard let albums = user.albums as? Set<AlbumEntity> else { return [] }
        return Array(albums).sorted { lhs, rhs in
            func rank(_ album: AlbumEntity) -> Int {
                if let slot = album.ownedStoryLightSlot { return slot - 1 }
                return album.isExternalStoryLight ? 2 : 3
            }

            let leftRank = rank(lhs)
            let rightRank = rank(rhs)
            if leftRank != rightRank { return leftRank < rightRank }

            if lhs.isExternalStoryLight, rhs.isExternalStoryLight,
               lhs.receivedAt != rhs.receivedAt {
                return (lhs.receivedAt ?? .distantPast) > (rhs.receivedAt ?? .distantPast)
            }
            let nameOrder = (lhs.name ?? "").localizedCaseInsensitiveCompare(rhs.name ?? "")
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return (lhs.id?.uuidString ?? "") < (rhs.id?.uuidString ?? "")
        }
    }

    func getAlbum(byId id: UUID) -> AlbumEntity? {
        let context = viewContext
        let fetchRequest: NSFetchRequest<AlbumEntity> = AlbumEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", id as CVarArg)

        return try? context.fetch(fetchRequest).first
    }

    func canAddImage(to album: AlbumEntity) -> Bool {
        guard !album.isExternalStoryLight else { return false }
        guard let images = album.images as? Set<ImageEntity> else { return true }
        let currentCount = Int32(images.count)
        return currentCount < album.maxImages
    }

    func getImageCount(for album: AlbumEntity) -> Int {
        guard let images = album.images as? Set<ImageEntity> else { return 0 }
        return images.count
    }

    /// Story Light 1 first, then Story Light 2. Received stories are never
    /// considered, even if an older app imported one with the same display name.
    func resolveTargetAlbum(for user: UserEntity) -> AlbumEntity? {
        let albums = getAlbums(for: user)
        guard !albums.isEmpty else { return nil }

        let album1 = albums.first { $0.ownedStoryLightSlot == 1 }
        let album2 = albums.first { $0.ownedStoryLightSlot == 2 }

        if let album1, canAddImage(to: album1) {
            return album1
        }
        if let album2, canAddImage(to: album2) {
            return album2
        }
        return nil
    }

    /// Saves to the next available owned Story Light (camera or gallery import).
    func addImageToAvailableCapsule(
        image: UIImage,
        importSource: ImageImportSource = .camera,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard let user = UserManager.shared.getCurrentUser() else {
            completion(false, "Please sign in to save photos.")
            return
        }

        guard let album = resolveTargetAlbum(for: user) else {
            completion(false, "Both Story Lights are full. Delete photos to make room for new imports.")
            return
        }

        addImage(to: album, image: image, importSource: importSource, completion: completion)
    }

    func addImage(
        to album: AlbumEntity,
        image: UIImage,
        importSource: ImageImportSource = .camera,
        completion: @escaping (Bool, String?) -> Void
    ) {
        let context = viewContext

        guard !album.isExternalStoryLight else {
            completion(false, "External Story Lights are read-only and cannot receive new photos.")
            return
        }

        // Check if album is full
        guard canAddImage(to: album) else {
            completion(false, "Album '\(album.name ?? "Unknown")' has reached the maximum limit of \(album.maxImages) images.")
            return
        }

        // Save image to file system
        ImageStorageManager.shared.saveImage(image) { [weak self] result in
            guard self != nil else { return }
            switch result {
            case .success(let filePath):
                // Create image entity
                let imageEntity = ImageEntity(context: context)
                imageEntity.id = UUID()
                imageEntity.timestamp = Date()
                // Do not collect or store location data
                imageEntity.latitude = 0
                imageEntity.longitude = 0
                imageEntity.filePath = filePath
                imageEntity.isIndexed = false
                imageEntity.importSource = importSource.rawValue
                imageEntity.width = Int32(image.size.width)
                imageEntity.height = Int32(image.size.height)
                imageEntity.album = album

                do {
                    try context.save()
                    NotificationCenter.default.post(name: .storyLightRepositoryDidChange, object: album.objectID)

                    // Queue for indexing
                    IndexingQueue.shared.addImage(imageEntity)

                    completion(true, nil)
                } catch {
                    context.delete(imageEntity)
                    ImageStorageManager.shared.deleteImage(at: filePath)
                    completion(false, "Failed to save image: \(error.localizedDescription)")
                }

            case .failure(let error):
                completion(false, "Failed to save image file: \(error.localizedDescription)")
            }
        }
    }

    func getImages(for album: AlbumEntity) -> [ImageEntity] {
        guard let images = album.images as? Set<ImageEntity> else { return [] }
        return Array(images).sorted { ($0.timestamp ?? Date.distantPast) > ($1.timestamp ?? Date.distantPast) }
    }

    func deleteImage(_ imageEntity: ImageEntity, completion: @escaping (Bool, String?) -> Void) {
        deleteImages([imageEntity], completion: completion)
    }

    /// Deletes multiple images in one save transaction.
    func deleteImages(_ imageEntities: [ImageEntity], completion: @escaping (Bool, String?) -> Void) {
        guard !imageEntities.isEmpty else {
            completion(true, nil)
            return
        }

        let context = viewContext

        let filePaths = imageEntities.compactMap(\.filePath)
        imageEntities.forEach(context.delete)

        do {
            try context.save()
            filePaths.forEach { ImageStorageManager.shared.deleteImage(at: $0) }
            NotificationCenter.default.post(name: .storyLightRepositoryDidChange, object: nil)
            completion(true, nil)
        } catch {
            context.rollback()
            completion(false, "Failed to delete images: \(error.localizedDescription)")
        }
    }

    func deleteAllImages(from album: AlbumEntity, completion: @escaping (Bool, String?) -> Void) {
        let context = viewContext

        // Get all images in the album
        guard let images = album.images as? Set<ImageEntity> else {
            completion(true, nil)
            return
        }

        let filePaths = images.compactMap(\.filePath)
        images.forEach(context.delete)

        do {
            try context.save()
            filePaths.forEach { ImageStorageManager.shared.deleteImage(at: $0) }
            NotificationCenter.default.post(name: .storyLightRepositoryDidChange, object: album.objectID)
            completion(true, nil)
        } catch {
            context.rollback()
            completion(false, "Failed to delete all images: \(error.localizedDescription)")
        }
    }

    /// Deletes an imported Story Light as one Core Data transaction, then removes
    /// its image files only after the database no longer references them.
    func deleteExternalStoryLight(
        _ album: AlbumEntity,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard album.isExternalStoryLight else {
            completion(false, "Story Light 1 and Story Light 2 cannot be deleted. You can open either one and delete all of its photos.")
            return
        }

        let context = viewContext
        let filePaths = (album.images as? Set<ImageEntity> ?? []).compactMap(\.filePath)
        context.delete(album)

        do {
            try context.save()
            filePaths.forEach { ImageStorageManager.shared.deleteImage(at: $0) }
            NotificationCenter.default.post(name: .storyLightRepositoryDidChange, object: nil)
            completion(true, nil)
        } catch {
            context.rollback()
            completion(false, "Failed to delete the external Story Light: \(error.localizedDescription)")
        }
    }
}
