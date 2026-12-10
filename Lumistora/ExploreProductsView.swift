import ImageIO
import SwiftUI
import UIKit

/// Shares the complete stored photo to the Google app's Lens action.
struct ExploreProductsView: View {
    private let image: ImageEntity?
    private let sourceImage: UIImage?
    @Environment(\.dismiss) private var dismiss
    @State private var sharedPhoto: LensPhoto?
    @State private var temporaryPhotoURL: URL?
    @State private var isPreparing = false
    @State private var error: String?

    init(image: ImageEntity) {
        self.image = image
        self.sourceImage = nil
    }

    init(image: UIImage) {
        self.image = nil
        self.sourceImage = image
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(.cyan)
                Text("Search this photo with Google Lens")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text("Choose Google’s image search action from the share sheet. If it isn’t offered, save the photo to Photos and select it in Google Lens.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if isPreparing {
                    ProgressView("Preparing photo…")
                } else {
                    Button { Task { await preparePhoto() } } label: {
                        Label("Search with Google Lens", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Explore Products")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .sheet(item: $sharedPhoto, onDismiss: removeTemporaryPhoto) { item in
                LensActivitySheet(url: item.url)
            }
            .alert("Couldn’t Share Photo", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("OK", role: .cancel) { error = nil } } message: {
                Text(error ?? "Please try again.")
            }
        }
    }

    @MainActor
    private func preparePhoto() async {
        guard !isPreparing, let path = image?.filePath ?? (sourceImage == nil ? nil : "in-memory") else {
            error = "This photo is no longer available."
            return
        }
        isPreparing = true
        defer { isPreparing = false }
        // Keep full-resolution bytes out of SwiftUI state and the main thread.
        let inMemoryImage = sourceImage
        let prepared = await Task.detached(priority: .userInitiated) { () -> URL? in
            guard let data = inMemoryImage?.jpegData(compressionQuality: 0.9)
                    ?? ImageStorageManager.shared.loadImageData(from: path),
                  CGImageSourceCreateWithData(data as CFData, nil) != nil else { return nil }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("lumistora-lens-\(UUID().uuidString).jpg")
            do { try data.write(to: url, options: .atomic); return url }
            catch { return nil }
        }.value
        if let prepared {
            temporaryPhotoURL = prepared
            sharedPhoto = LensPhoto(url: prepared)
        }
        else { error = "The photo could not be prepared for Google Lens." }
    }

    private func removeTemporaryPhoto() {
        guard let url = temporaryPhotoURL else { return }
        try? FileManager.default.removeItem(at: url)
        temporaryPhotoURL = nil
    }
}

private struct LensPhoto: Identifiable {
    let id = UUID()
    let url: URL
}

private struct LensActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let item: Any = UIImage(contentsOfFile: url.path).map { $0 as Any } ?? url
        return UIActivityViewController(activityItems: [item], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
