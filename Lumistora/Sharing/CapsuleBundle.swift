//
//  CapsuleBundle.swift
//  Lumistora
//
//  SCAP1 binary container: a manifest plus the raw image bytes, serialized into a
//  single Data so it can be encrypted as one blob. Layout (see PROTOCOL.md):
//
//    "SCAP1\n"            6 bytes  magic
//    manifestLength       4 bytes  uint32 big-endian
//    manifest             N bytes  UTF-8 JSON
//    image[0..]           raw bytes, lengths from manifest.images[i].byteLength
//

import Foundation

enum CapsuleBundleError: Error, LocalizedError {
    case badMagic
    case truncated
    case manifestDecodeFailed
    case imageLengthMismatch

    var errorDescription: String? {
        switch self {
        case .badMagic: return "Not a Lumistora bundle."
        case .truncated: return "The capsule data is incomplete."
        case .manifestDecodeFailed: return "The capsule manifest is unreadable."
        case .imageLengthMismatch: return "The capsule images are corrupted."
        }
    }
}

/// A decoded capsule: its manifest paired with each image's bytes (same order).
struct DecodedCapsule {
    let manifest: CapsuleManifest
    let imageData: [Data]
}

enum CapsuleBundle {

    private static let magic = Data("SCAP1\n".utf8)

    private static func jsonEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static func jsonDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Serializes a manifest + ordered image bytes into the SCAP1 plaintext.
    static func encode(manifest: CapsuleManifest, images: [Data]) throws -> Data {
        let manifestData = try jsonEncoder().encode(manifest)

        var out = Data()
        out.append(magic)
        var len = UInt32(manifestData.count).bigEndian
        withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
        out.append(manifestData)
        for image in images { out.append(image) }
        return out
    }

    /// Parses an SCAP1 plaintext back into a manifest and its image blobs.
    static func decode(_ data: Data) throws -> DecodedCapsule {
        var cursor = 0

        func read(_ count: Int) throws -> Data {
            guard cursor + count <= data.count else { throw CapsuleBundleError.truncated }
            defer { cursor += count }
            return data.subdata(in: cursor..<(cursor + count))
        }

        guard try read(magic.count) == magic else { throw CapsuleBundleError.badMagic }

        let lenBytes = try read(4)
        let manifestLength = lenBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }

        let manifestData = try read(Int(manifestLength))
        guard let manifest = try? jsonDecoder().decode(CapsuleManifest.self, from: manifestData) else {
            throw CapsuleBundleError.manifestDecodeFailed
        }

        var images: [Data] = []
        images.reserveCapacity(manifest.images.count)
        for image in manifest.images {
            guard image.byteLength >= 0 else { throw CapsuleBundleError.imageLengthMismatch }
            images.append(try read(image.byteLength))
        }
        return DecodedCapsule(manifest: manifest, imageData: images)
    }
}
