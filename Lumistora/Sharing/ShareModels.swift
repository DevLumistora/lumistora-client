//
//  ShareModels.swift
//  Lumistora
//
//  Codable models for the capsule bundle manifest and the Capsule Share API v2
//  (directed, end-to-end-encrypted transfers). Mirrors
//  backend/capsule-service/PROTOCOL.md.
//

import Foundation

// MARK: - Bundle manifest (lives inside the encrypted SCAP1 container)

struct CapsuleManifest: Codable {
    var schemaVersion: Int = 2
    var capsuleName: String
    var createdAt: Date
    /// Sender identity — carried only inside the encrypted bundle (never seen by
    /// the server) so the receiver can attribute, block, or report the sender.
    var senderId: String?
    var senderUsername: String?
    var senderName: String?
    var images: [ManifestImage]
    /// Missing permission on older shares is treated as read-only.
    var allowsDownloads: Bool? = nil
    var sourceAlbumId: String? = nil

    var canDownload: Bool { allowsDownloads == true }
}

struct ManifestImage: Codable {
    var id: String
    var mime: String
    var byteLength: Int
    var width: Int
    var height: Int
    var metadata: ImageMetadataPayload
}

/// Transferable, ML-free copy of an image's detected metadata. Person/face data
/// is intentionally omitted from shared bundles for privacy.
struct ImageMetadataPayload: Codable {
    var searchableText: String
    var labels: [Tag]
    var objects: [Tag]
    var brands: [BrandTag]
    var scenes: [Tag]
    var colors: [Tag]

    struct Tag: Codable {
        var name: String
        var confidence: Double
    }

    struct BrandTag: Codable {
        var name: String
        var confidence: Double
        var boundingBox: Box?
        struct Box: Codable { var x: Double; var y: Double; var w: Double; var h: Double }
    }
}

// MARK: - Identity / directory DTOs

struct RegisterRequest: Codable {
    let username: String
    let publicKey: String
    let displayName: String?
}

struct RegisterResponse: Codable {
    let username: String
    let publicKey: String
}

struct UsernameCheckResponse: Codable {
    let available: Bool
    let username: String?
}

struct UserLookupResponse: Codable {
    let uid: String
    let username: String
    let displayName: String?
    let publicKey: String
}

struct DeleteAccountResponse: Codable {
    let status: String
}

struct FeedbackRequest: Codable {
    /// Stable across a retry so the mail provider can deduplicate the send.
    let requestId: String
    let message: String
    let replyEmail: String?
    let appVersion: String
    let device: String
    let osVersion: String
}

struct FeedbackResponse: Codable {
    let status: String
    let deliveryId: String?
}

// MARK: - Directed share DTOs

struct CreateShareRequest: Codable {
    let shareId: String
    let recipientUsername: String
    let sizeBytes: Int
    let sha256: String
    let wrappedKey: WrappedKey
    let label: String?
    let itemCount: Int?
    let ttlHours: Int?
    let allowsDownloads: Bool
    let sourceAlbumId: String
    let imageIds: [String]
}

struct CreateShareResponse: Codable {
    let shareId: String
    let recipientUsername: String
    let status: String
    let expiresAt: String
}

struct InboxResponse: Codable {
    let items: [InboxItem]
}

struct InboxItem: Codable, Identifiable {
    let shareId: String
    let senderUid: String?
    let senderUsername: String?
    let label: String?
    let itemCount: Int?
    let sizeBytes: Int
    let createdAt: String?
    let expiresAt: String?
    var allowsDownloads: Bool? = nil
    var discussionId: String? = nil

    var id: String { shareId }
}

struct AcceptResponse: Codable {
    let shareId: String
    let ticket: String
    let downloadPath: String
    let ticketTtlSeconds: Int
    let sizeBytes: Int
    let sha256: String
    let wrappedKey: WrappedKey
    let senderUid: String?
    let senderUsername: String?
    let label: String?
    let itemCount: Int?
    var allowsDownloads: Bool? = nil
    var discussionId: String? = nil
}

struct ShareStatusResponse: Codable {
    let shareId: String
    let status: String
}

struct StoryLightStatusResponse: Codable {
    let status: String
}

struct LiveMemberResponse: Decodable {
    let members: [Member]
    struct Member: Decodable {
        let uid: String
        let publicKey: String
    }
}

struct LivePhotoListResponse: Decodable {
    let items: [Item]
    let nextCursor: String?
    struct Item: Decodable {
        let photoId: String
        let deleted: Bool
        let sizeBytes: Int?
        let sha256: String?
        let wrappedKey: WrappedKey?
    }
}

struct LivePhotoRegistration: Encodable {
    let sizeBytes: Int
    let sha256: String
    let wrappedKeys: [String: WrappedKey]
}

/// Structured error envelope returned by the service: `{ "error": { code, message } }`.
struct APIErrorEnvelope: Codable {
    let error: APIErrorBody
    struct APIErrorBody: Codable { let code: String; let message: String }
}
