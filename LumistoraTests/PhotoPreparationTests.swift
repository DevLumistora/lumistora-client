import Testing
import UIKit
@testable import Lumistora

struct PhotoPreparationTests {
    @Test @MainActor
    func largeCameraPhotoIsStoredAtBoundedDimensions() throws {
        let size = CGSize(width: 3200, height: 2400)
        let source = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }

        let encoded = try #require(ImageStorageManager.shared.encodedJPEG(source))
        let stored = try #require(UIImage(data: encoded))
        #expect(max(stored.size.width, stored.size.height) <= 1920)
        #expect(stored.size.width > 0 && stored.size.height > 0)
    }
}
