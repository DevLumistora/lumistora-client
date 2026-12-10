import Foundation
import Photos

enum PhotoLibraryExportError: Error, LocalizedError {
    case noPhotos
    case permissionDenied
    case unreadablePhotos
    case indexingInProgress
    case downloadsNotAllowed

    var errorDescription: String? {
        switch self {
        case .noPhotos:
            return "This Story Light has no photos to download."
        case .permissionDenied:
            return "Allow Lumistora to add photos in Settings, then try again."
        case .unreadablePhotos:
            return "The photos could not be read from this Story Light."
        case .indexingInProgress:
            return "This Story Light is finishing photo indexing. Please try again in a moment."
        case .downloadsNotAllowed:
            return "This Story Light is read-only. The sender hasn’t allowed downloads."
        }
    }
}

enum PhotoLibraryExporter {
    /// Adds every readable image in a Story Light to the iPhone photo library.
    /// Both owned and received folders use the same local encrypted-import files.
    @MainActor
    static func export(_ album: AlbumEntity) async throws -> Int {
        guard album.canDownloadPhotos else {
            throw PhotoLibraryExportError.downloadsNotAllowed
        }
        guard !IndexingQueue.shared.isIndexing(album) else {
            throw PhotoLibraryExportError.indexingInProgress
        }
        let images = AlbumManager.shared.getImages(for: album)
        guard !images.isEmpty else { throw PhotoLibraryExportError.noPhotos }

        let imageData = images.compactMap { image -> Data? in
            guard let path = image.filePath else { return nil }
            return ImageStorageManager.shared.loadImageData(from: path)
        }
        guard !imageData.isEmpty else { throw PhotoLibraryExportError.unreadablePhotos }

        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let authorization: PHAuthorizationStatus
        if current == .notDetermined {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        } else {
            authorization = current
        }
        guard authorization == .authorized || authorization == .limited else {
            throw PhotoLibraryExportError.permissionDenied
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                for data in imageData {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: data, options: nil)
                }
            } completionHandler: { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: PhotoLibraryExportError.unreadablePhotos)
                }
            }
        }

        return imageData.count
    }
}
