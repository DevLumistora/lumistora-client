import SwiftUI

/// A small branded activity indicator used only for operations where the user
/// must wait (saving, verification, secure opening, or deletion).
struct StoryLightLoadingIndicator: View {
    var size: CGFloat = 34
    var tint: Color = .blue

    @State private var rotation: Double = 0
    @State private var glow = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.16), lineWidth: 3)
            Circle()
                .trim(from: 0.08, to: 0.72)
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.2), tint, .purple, tint.opacity(0.2)], center: .center),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(rotation))
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(tint)
                .scaleEffect(glow ? 1.08 : 0.86)
                .opacity(glow ? 1 : 0.62)
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                rotation = 360
            }
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                glow = true
            }
        }
        .accessibilityLabel("Loading")
    }
}

struct StoryLightLoadingOverlay: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        ZStack {
            Color.black.opacity(0.34).ignoresSafeArea()

            VStack(spacing: 12) {
                StoryLightLoadingIndicator(size: 42, tint: .white)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.78))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.24), radius: 16, y: 8)
        }
    }
}
