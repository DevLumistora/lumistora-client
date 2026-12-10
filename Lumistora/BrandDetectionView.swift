import SwiftUI

struct BrandDetectionView: View {
    let brands: [BrandDetectionResult]
    let productInfo: ProductInfo?
    let sourceImage: UIImage?
    @State private var showLens = false
    
    init(brands: [BrandDetectionResult], productInfo: ProductInfo? = nil, sourceImage: UIImage? = nil) {
        self.brands = brands
        self.productInfo = productInfo
        self.sourceImage = sourceImage
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "sparkles")
                    .foregroundColor(.blue)
                    .font(.title2)
                
                Text("Detected Brands")
                    .font(.title2)
                    .fontWeight(.bold)
            }
            
            if brands.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 40))
                        .foregroundColor(.gray)
                    
                    Text("No brands detected")
                        .font(.headline)
                        .foregroundColor(.secondary)
                    
                    Text("This image doesn't contain any recognizable brand logos")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(Array(brands.enumerated()), id: \.offset) { index, brand in
                        BrandCard(brand: brand)
                    }
                }
            }
            
            if sourceImage != nil {
                Button { showLens = true } label: {
                    Label("Search with Google Lens", systemImage: "viewfinder")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 8)
            }
        }
        .padding()
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(.thinMaterial)
                
                RoundedRectangle(cornerRadius: 16)
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                Color.white.opacity(0.3),
                                Color.white.opacity(0.1)
                            ]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.5),
                            Color.white.opacity(0.2)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.08), radius: 12, y: 6)
        .sheet(isPresented: $showLens) {
            if let sourceImage { ExploreProductsView(image: sourceImage) }
        }
    }
}

struct BrandCard: View {
    let brand: BrandDetectionResult
    
    var body: some View {
        HStack(spacing: 12) {
            // Brand icon
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.1))
                    .frame(width: 50, height: 50)
                
                Image(systemName: "tag.fill")
                    .foregroundColor(.blue)
                    .font(.title3)
            }
            
            // Brand information
            VStack(alignment: .leading, spacing: 4) {
                Text(brand.brandName)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundColor(.primary)
                
                HStack {
                    Text("Confidence:")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    Text("\(Int(brand.confidence * 100))%")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundColor(confidenceColor)
                }
                
                if let boundingBox = brand.boundingBox {
                    Text("Position: \(Int(boundingBox.origin.x)), \(Int(boundingBox.origin.y))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            
            Spacer()
            
            // Confidence indicator
            VStack {
                Circle()
                    .fill(confidenceColor)
                    .frame(width: 12, height: 12)
                
                Text("\(Int(brand.confidence * 100))%")
                    .font(.caption2)
                    .fontWeight(.medium)
                    .foregroundColor(confidenceColor)
            }
        }
        .padding()
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.ultraThinMaterial)
                
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                Color.white.opacity(0.25),
                                Color.white.opacity(0.1)
                            ]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.4),
                            Color.white.opacity(0.15)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
    }
    
    private var confidenceColor: Color {
        if brand.confidence >= 0.8 {
            return .green
        } else if brand.confidence >= 0.6 {
            return .orange
        } else {
            return .red
        }
    }
}

#Preview {
    BrandDetectionView(
        brands: [
            BrandDetectionResult(
                brandName: "Nike",
                confidence: 0.95,
                boundingBox: CGRect(x: 100, y: 50, width: 200, height: 100)
            ),
            BrandDetectionResult(
                brandName: "Apple",
                confidence: 0.75,
                boundingBox: CGRect(x: 300, y: 150, width: 150, height: 80)
            )
        ],
        productInfo: ProductInfo(gender: "men", brand: "Nike", product: "shoe")
    )
}
