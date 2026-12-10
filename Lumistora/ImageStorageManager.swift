import Foundation
import UIKit

class ImageStorageManager {
    static let shared = ImageStorageManager()
    
    private let fileManager = FileManager.default
    private var imagesDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let imagesDir = appSupport.appendingPathComponent("Images", isDirectory: true)
        
        // Create directory if it doesn't exist
        if !fileManager.fileExists(atPath: imagesDir.path) {
            try? fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true, attributes: nil)
        }
        
        return imagesDir
    }
    
    private init() {}
    
    func saveImage(_ image: UIImage, completion: @escaping (Result<String, Error>) -> Void) {
        // Generate unique filename
        let filename = "\(UUID().uuidString).jpg"
        let fileURL = imagesDirectory.appendingPathComponent(filename)
        
        // Save as JPEG with compression
        guard let imageData = encodedJPEG(image) else {
            completion(.failure(NSError(domain: "ImageStorageManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to convert image to JPEG"])))
            return
        }
        
        do {
            try imageData.write(to: fileURL)
            // Return only the filename (relative path), not the absolute path
            // This ensures path changes don't break image loading
            completion(.success(filename))
        } catch {
            completion(.failure(error))
        }
    }

    func encodedJPEG(_ image: UIImage) -> Data? {
        compressAndDownscale(image).jpegData(compressionQuality: 0.7)
    }
    
    /// Returns the raw stored JPEG bytes for a path (used when bundling a capsule
    /// for sharing, to avoid a needless re-encode).
    func loadImageData(from path: String) -> Data? {
        let filename = path.contains("/") ? (path as NSString).lastPathComponent : path
        let fullPath = imagesDirectory.appendingPathComponent(filename).path
        guard fileManager.fileExists(atPath: fullPath) else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: fullPath))
    }

    /// Persists raw JPEG bytes (used when importing a received capsule). Returns
    /// the stored filename to record in `ImageEntity.filePath`.
    func saveImageData(_ data: Data) throws -> String {
        let filename = "\(UUID().uuidString).jpg"
        let fileURL = imagesDirectory.appendingPathComponent(filename)
        try data.write(to: fileURL)
        return filename
    }

    func loadImage(from path: String) -> UIImage? {
        // Extract filename from path (handles both absolute paths and filenames)
        let filename: String
        if path.contains("/") {
            // If path contains "/", it's an absolute path - extract filename for backward compatibility
            filename = (path as NSString).lastPathComponent
        } else {
            // If no "/", it's already just a filename
            filename = path
        }
        
        // Always reconstruct the full path using current Application Support directory
        // This ensures path changes (e.g., after simulator restart) don't break image loading
        let fullPath = imagesDirectory.appendingPathComponent(filename).path
        
        // Load image from reconstructed path
        guard fileManager.fileExists(atPath: fullPath) else {
            return nil
        }
        
        return UIImage(contentsOfFile: fullPath)
    }
    
    func deleteImage(at path: String) {
        // Extract filename from path (handles both absolute paths and filenames)
        let filename: String
        if path.contains("/") {
            // If path contains "/", it's an absolute path - extract filename for backward compatibility
            filename = (path as NSString).lastPathComponent
        } else {
            // If no "/", it's already just a filename
            filename = path
        }
        
        // Reconstruct the full path using current Application Support directory
        let fullPath = imagesDirectory.appendingPathComponent(filename).path
        
        guard fileManager.fileExists(atPath: fullPath) else { return }
        try? fileManager.removeItem(atPath: fullPath)
    }
    
    private func compressAndDownscale(_ image: UIImage) -> UIImage {
        let maxDimension: CGFloat = 1920 // Max dimension for storage
        let originalSize = image.size
        guard originalSize.width > 0, originalSize.height > 0 else { return image }
        let ratio = min(1, maxDimension / max(originalSize.width, originalSize.height))
        if ratio == 1 && image.imageOrientation == .up { return image }
        let newSize = CGSize(width: max(1, (originalSize.width * ratio).rounded()),
                             height: max(1, (originalSize.height * ratio).rounded()))
        
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            // UIImage.draw applies EXIF orientation while rendering at the
            // final size, avoiding a full-resolution intermediate bitmap.
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
