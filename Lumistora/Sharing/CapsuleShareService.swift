//
//  CapsuleShareService.swift
//  Lumistora
//
//  Orchestrates directed, end-to-end-encrypted capsule sharing between users
//  identified by @username. Sending: package → encrypt with a random content key
//  → upload ciphertext → wrap the content key to the recipient's public key →
//  register the share. Receiving (from the inbox): accept → download → verify →
//  unwrap with the device private key → decrypt → hand back a decoded capsule.
//  No key material ever reaches the server in the clear.
//

import Foundation
import CoreData
import CryptoKit
import FirebaseAuth
import FirebaseStorage

enum CapsuleShareError: Error, LocalizedError {
    case notSignedIn
    case emptyCapsule
    case missingImageData

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Verify your phone number to share or receive capsules."
        case .emptyCapsule: return "This capsule has no photos to share."
        case .missingImageData: return "Some photos could not be read from storage."
        }
    }
}

final class CapsuleShareService {
    static let shared = CapsuleShareService()
    private init() {}

    private let storage = Storage.storage()

    private var isDurable: Bool {
        guard let user = Auth.auth().currentUser else { return false }
        return !user.isAnonymous
    }

    // MARK: - Sending

    /// Packages, encrypts and uploads a capsule, wraps its content key to
    /// `recipient`, then registers the directed share.
    @discardableResult
    func shareCapsule(
        _ album: AlbumEntity,
        to recipient: UserLookupResponse,
        ttlHours: Int = 336
    ) async throws -> CreateShareResponse {
        guard isDurable, let uid = Auth.auth().currentUser?.uid else {
            throw CapsuleShareError.notSignedIn
        }

        // Read Core Data + files on the main actor (viewContext is main-bound),
        // then encrypt/upload off the main thread.
        let (manifest, imageData) = try await buildManifest(for: album)
        guard !imageData.isEmpty else { throw CapsuleShareError.emptyCapsule }

        let plaintext = try CapsuleBundle.encode(manifest: manifest, images: imageData)
        let contentKey = CapsuleCrypto.newKey()
        let blob = try CapsuleCrypto.seal(plaintext, with: contentKey)
        let sha256 = CapsuleCrypto.sha256Hex(blob)
        let shareId = UUID().uuidString.lowercased()

        // 1) Upload ciphertext (Storage rules permit owner-only write here).
        let ref = storage.reference(withPath: "shares/\(uid)/\(shareId).bin")
        let meta = StorageMetadata()
        meta.contentType = "application/octet-stream"
        _ = try await ref.putDataAsync(blob, metadata: meta)

        do {
            // 2) Wrap the content key to the recipient's published public key.
            let recipientPublicKey = try CapsuleKeyStore.publicKey(fromBase64URL: recipient.publicKey)
            let wrappedKey = try CapsuleCrypto.wrapKey(contentKey, to: recipientPublicKey, shareId: shareId)

            // 3) Register the directed share.
            let request = CreateShareRequest(
                shareId: shareId,
                recipientUsername: recipient.username,
                sizeBytes: blob.count,
                sha256: sha256,
                wrappedKey: wrappedKey,
                label: manifest.capsuleName,
                itemCount: manifest.images.count,
                ttlHours: ttlHours)
            let response: CreateShareResponse = try await BackendClient.shared.post(
                "v1/shares", body: request)

            AnalyticsService.shared.log(.capsuleShared, ["item_count": manifest.images.count])
            await UserActivityRecorder.shared.recordActivity("capsule_shared")
            return response
        } catch {
            // Registration failed after upload — clean up the orphan ciphertext.
            try? await ref.delete()
            throw error
        }
    }

    // MARK: - Receiving

    /// Lists the caller's pending incoming shares.
    func inbox() async throws -> [InboxItem] {
        let response: InboxResponse = try await BackendClient.shared.get("v1/inbox")
        return response.items
    }

    /// Accepts an inbox item: downloads, verifies, unwraps and decrypts it.
    func accept(_ item: InboxItem) async throws -> DecodedCapsule {
        guard isDurable else { throw CapsuleShareError.notSignedIn }

        let accept: AcceptResponse = try await BackendClient.shared.post(
            "v1/shares/\(item.shareId)/accept")

        let blob = try await BackendClient.shared.downloadBlob(
            path: accept.downloadPath, ticket: accept.ticket)
        guard CapsuleCrypto.sha256Hex(blob) == accept.sha256 else {
            throw CapsuleCryptoError.integrityMismatch
        }

        let privateKey = try CapsuleKeyStore.shared.loadOrCreatePrivateKey()
        let contentKey = try CapsuleCrypto.unwrapKey(
            accept.wrappedKey, using: privateKey, shareId: item.shareId)

        let plaintext = try CapsuleCrypto.open(blob, with: contentKey)
        let decoded = try CapsuleBundle.decode(plaintext)

        AnalyticsService.shared.log(.capsuleReceived, ["item_count": decoded.manifest.images.count])
        await UserActivityRecorder.shared.recordActivity("capsule_received")
        return decoded
    }

    /// Declines an inbox item; the server deletes the ciphertext.
    func decline(_ item: InboxItem) async throws {
        let _: ShareStatusResponse = try await BackendClient.shared.post(
            "v1/shares/\(item.shareId)/decline")
        AnalyticsService.shared.log(.capsuleDeclined)
    }

    // MARK: - Manifest building

    @MainActor
    private func buildManifest(for album: AlbumEntity) throws -> (CapsuleManifest, [Data]) {
        let images = AlbumManager.shared.getImages(for: album)
        var manifestImages: [ManifestImage] = []
        var blobs: [Data] = []

        for image in images {
            guard let path = image.filePath,
                  let data = ImageStorageManager.shared.loadImageData(from: path) else {
                continue // skip unreadable photos rather than failing the whole share
            }
            let id = image.id?.uuidString ?? UUID().uuidString
            manifestImages.append(ManifestImage(
                id: id,
                mime: "image/jpeg",
                byteLength: data.count,
                width: Int(image.width),
                height: Int(image.height),
                metadata: metadataPayload(from: image)
            ))
            blobs.append(data)
        }

        let manifest = CapsuleManifest(
            schemaVersion: 2,
            capsuleName: album.name ?? "Capsule",
            createdAt: Date(),
            senderId: Auth.auth().currentUser?.uid,
            senderUsername: ProfileManager.shared.username,
            senderName: Auth.auth().currentUser?.displayName,
            images: manifestImages
        )
        return (manifest, blobs)
    }

    private func metadataPayload(from image: ImageEntity) -> ImageMetadataPayload {
        func tags(_ set: NSSet?, name: (NSManagedObject) -> String?, conf: (NSManagedObject) -> Double)
            -> [ImageMetadataPayload.Tag] {
            (set as? Set<NSManagedObject> ?? []).compactMap { obj in
                guard let n = name(obj), !n.isEmpty else { return nil }
                return ImageMetadataPayload.Tag(name: n, confidence: conf(obj))
            }
        }

        let labels = tags(image.labels, name: { ($0 as? LabelEntity)?.name }, conf: { ($0 as? LabelEntity)?.confidence ?? 0 })
        let objects = tags(image.objects, name: { ($0 as? ObjectEntity)?.name }, conf: { ($0 as? ObjectEntity)?.confidence ?? 0 })
        let scenes = tags(image.scenes, name: { ($0 as? SceneEntity)?.name }, conf: { ($0 as? SceneEntity)?.confidence ?? 0 })
        let colors = tags(image.colors, name: { ($0 as? ColorEntity)?.name }, conf: { ($0 as? ColorEntity)?.confidence ?? 0 })

        let brands: [ImageMetadataPayload.BrandTag] = (image.brands as? Set<BrandEntity> ?? []).compactMap { brand in
            guard let name = brand.name, !name.isEmpty else { return nil }
            let box = ImageMetadataPayload.BrandTag.Box(
                x: brand.boundingBoxX, y: brand.boundingBoxY,
                w: brand.boundingBoxWidth, h: brand.boundingBoxHeight)
            return ImageMetadataPayload.BrandTag(name: name, confidence: brand.confidence, boundingBox: box)
        }

        // Faces / person data are deliberately excluded from shared bundles.
        return ImageMetadataPayload(
            searchableText: image.searchableText ?? "",
            labels: labels, objects: objects, brands: brands, scenes: scenes, colors: colors)
    }
}
