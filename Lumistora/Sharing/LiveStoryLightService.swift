import CoreData
import CryptoKit
import Foundation
import UIKit

enum LiveStoryLightError: LocalizedError {
    case unavailable
    case tooLarge
    case full
    case invalidPhoto

    var errorDescription: String? {
        switch self {
        case .unavailable: "This shared Story Light is no longer available."
        case .tooLarge: "This photo is too large for a shared Story Light."
        case .full: "This Story Light is full. Delete a photo to make space."
        case .invalidPhoto: "This photo could not be prepared. Please try again."
        }
    }
}

@MainActor
final class LiveStoryLightService {
    static let shared = LiveStoryLightService()
    private init() {}

    func save(_ image: UIImage, to album: AlbumEntity, source: ImageImportSource) async throws {
        guard AlbumManager.shared.canAddImage(to: album) else { throw LiveStoryLightError.full }
        if !AuthManager.shared.hasDurableIdentity && !album.isExternalStoryLight {
            try await saveLocal(image, to: album, source: source)
            return
        }
        guard let threadID = album.commentThreadID else { throw LiveStoryLightError.unavailable }
        let status = try await CapsuleShareService.shared.storyLightStatus(threadID)
        if status.status == "not-shared" && !album.isExternalStoryLight {
            try await saveLocal(image, to: album, source: source)
            return
        }
        guard status.status == "active" else { throw LiveStoryLightError.unavailable }

        // JPEG scaling and encryption can be expensive for a camera image.
        // Keep both off the main actor while the save overlay stays responsive.
        let (data, sealed, contentKey) = try await Task.detached(priority: .userInitiated) {
            () throws -> (Data, Data, SymmetricKey) in
            guard let data = ImageStorageManager.shared.encodedJPEG(image) else {
                throw LiveStoryLightError.invalidPhoto
            }
            let contentKey = CapsuleCrypto.newKey()
            let sealed = try CapsuleCrypto.seal(data, with: contentKey)
            return (data, sealed, contentKey)
        }.value
        let photoID = UUID()
        let id = photoID.uuidString.lowercased()
        guard sealed.count <= 8 * 1024 * 1024 else { throw LiveStoryLightError.tooLarge }
        let base = "v1/story-lights/\(threadID)/photos/\(id)"
        try await BackendClient.shared.uploadEncryptedPhoto(sealed, path: base + "/blob")
        var registered = false
        for _ in 0..<2 {
            let members: LiveMemberResponse = try await BackendClient.shared.get("v1/story-lights/\(threadID)/members")
            var wrappedKeys: [String: WrappedKey] = [:]
            for member in members.members {
                let key = try CapsuleKeyStore.publicKey(fromBase64URL: member.publicKey)
                wrappedKeys[member.uid] = try CapsuleCrypto.wrapKey(contentKey, to: key, shareId: id)
            }
            let registration = LivePhotoRegistration(sizeBytes: sealed.count,
                sha256: CapsuleCrypto.sha256Hex(sealed), wrappedKeys: wrappedKeys)
            do {
                let _: StoryLightStatusResponse = try await BackendClient.shared.post(base, body: registration)
                registered = true
                break
            } catch let error as BackendError where error.apiCode == "INVALID_REQUEST"
                && error.localizedDescription.contains("Membership changed") {
                continue
            }
        }
        guard registered else { throw LiveStoryLightError.unavailable }
        // Remote commit is authoritative. A local storage failure must not be
        // reported as a failed upload, since retrying would create a duplicate.
        do {
            try AlbumManager.shared.importLivePhoto(data, photoID: photoID, into: album, source: source.rawValue)
        } catch {
            // The server and other members already have the photo. A refresh
            // can recover this device's copy without a second upload.
            Task { try? await sync(album) }
        }
    }

    func sync(_ album: AlbumEntity) async throws {
        guard !album.isDeleted else { return }
        guard let threadID = album.commentThreadID else { return }
        let status = try await CapsuleShareService.shared.storyLightStatus(threadID)
        if status.status == "deleted" {
            if album.isExternalStoryLight {
                AlbumManager.shared.removeReceivedStoryLightAfterRevocation(album) { _, _ in }
            } else {
                AlbumManager.shared.removeOwnedStoryLightAfterServerDeletion(album) { _, _ in }
            }
            throw LiveStoryLightError.unavailable
        }
        if status.status == "not-shared", album.isExternalStoryLight {
            AlbumManager.shared.removeReceivedStoryLightAfterRevocation(album) { _, _ in }
            throw LiveStoryLightError.unavailable
        }
        guard status.status == "active" else { return }
        var cursor: String?
        repeat {
            let path = "v1/story-lights/\(threadID)/photos"
            let query = cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []
            let list: LivePhotoListResponse = try await BackendClient.shared.get(path, query: query)
            for item in list.items {
            try Task.checkCancellation()
            let local = AlbumManager.shared.getImages(for: album)
                .first { $0.commentPhotoID == item.photoId.lowercased() }
            if item.deleted {
                if let local { try AlbumManager.shared.removePhotoAfterRemoteDeletion(local) }
                continue
            }
            guard local == nil, let size = item.sizeBytes, let sha = item.sha256,
                  let wrapped = item.wrappedKey, let photoID = UUID(uuidString: item.photoId) else { continue }
            let base = "v1/story-lights/\(threadID)/photos/\(item.photoId)"
            let blob = try await BackendClient.shared.downloadEncryptedPhoto(path: base + "/blob")
            guard blob.count == size, CapsuleCrypto.sha256Hex(blob) == sha else {
                throw CapsuleCryptoError.integrityMismatch
            }
            let privateKey = try CapsuleKeyStore.shared.loadOrCreatePrivateKey()
            let key = try CapsuleCrypto.unwrapKey(wrapped, using: privateKey, shareId: item.photoId)
            let plain = try CapsuleCrypto.open(blob, with: key)
            try AlbumManager.shared.importLivePhoto(plain, photoID: photoID, into: album, source: "received")
            }
            cursor = list.nextCursor
        } while cursor != nil
    }

    func deleteSharedPhoto(_ image: ImageEntity) async throws {
        guard let album = image.album, !album.isExternalStoryLight,
              let threadID = album.commentThreadID,
              let photoID = image.commentPhotoID else { throw LiveStoryLightError.unavailable }
        if !AuthManager.shared.hasDurableIdentity {
            try AlbumManager.shared.removePhotoAfterRemoteDeletion(image)
            return
        }
        let status = try await CapsuleShareService.shared.storyLightStatus(threadID)
        if status.status == "active" {
            let _: StoryLightStatusResponse = try await BackendClient.shared.delete(
                "v1/story-lights/\(threadID)/photos/\(photoID)")
        }
        guard status.status == "active" || status.status == "not-shared" else { throw LiveStoryLightError.unavailable }
        try AlbumManager.shared.removePhotoAfterRemoteDeletion(image)
    }

    private func saveLocal(_ image: UIImage, to album: AlbumEntity, source: ImageImportSource) async throws {
        try await withCheckedThrowingContinuation { continuation in
            AlbumManager.shared.addImage(to: album, image: image, importSource: source) { success, message in
                if success { continuation.resume() }
                else { continuation.resume(throwing: BackendError.transport(message ?? "Couldn’t save photo.")) }
            }
        }
    }
}
