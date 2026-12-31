import FaceCore
import simd
import SwiftUI

/// The original photo around one point of the face, at full resolution.
struct CloseUpView: View {
    struct Target: Identifiable {
        let id = UUID()
        let point: SIMD3<Float>
        let normal: SIMD3<Float>
    }

    let scan: ScanInfo
    let target: Target
    @Environment(\.dismiss) private var dismiss
    @Environment(ScanStore.self) private var store
    @State private var photo: CGImage?
    @State private var center = SIMD2<Float>.zero
    @State private var pixelsPerMillimetre: Float = 9
    @State private var width = 30.0
    @State private var message: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let picture {
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(alignment: .bottomLeading) { scaleBar }
                        .clipShape(.rect(cornerRadius: 16))
                        .accessibilityElement()
                        .accessibilityLabel("Close-up photo of the skin")
                    HStack {
                        Image(systemName: "plus.magnifyingglass").accessibilityHidden(true)
                        Slider(value: $width, in: 12...maxWidth) { Text("Width of the area") }
                        Image(systemName: "minus.magnifyingglass").accessibilityHidden(true)
                    }
                    Text("\(Int(displayedWidth.rounded())) mm wide. This is your original photo, without smoothing.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let message {
                    ContentUnavailableView("No close-up here", systemImage: "camera.metering.unknown", description: Text(message))
                } else { ProgressView() }
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("Close-up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .task { await load() }
    }

    /// Largest square area in millimetres that fits inside the original photo.
    private var maxWidth: Double {
        guard let photo, pixelsPerMillimetre > 0 else { return 90 }
        return max(12, min(90, Double(min(photo.width, photo.height)) / Double(pixelsPerMillimetre)))
    }

    private var displayedWidth: Double { min(width, maxWidth) }

    private var picture: CGImage? {
        guard let photo else { return nil }
        let side = CGFloat(Float(displayedWidth) * pixelsPerMillimetre)
        let limit = min(side, CGFloat(min(photo.width, photo.height)))
        let originX = min(max(CGFloat(center.x) - limit / 2, 0), CGFloat(photo.width) - limit)
        let originY = min(max(CGFloat(center.y) - limit / 2, 0), CGFloat(photo.height) - limit)
        return photo.cropping(to: CGRect(x: originX, y: originY, width: limit, height: limit).integral)
    }

    private var scaleBar: some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 4) {
                Text("5 mm").font(.caption.bold())
                Capsule().frame(width: area.size.width * 5 / displayedWidth, height: 4)
            }
            .foregroundStyle(.white)
            .shadow(color: .black, radius: 2)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    private func load() async {
        do {
            let views = try store.photoCameras(for: scan).enumerated().compactMap { index, camera in
                camera.view(of: target.point, normal: target.normal).map { (index: index, view: $0) }
            }
            guard let best = views.max(by: { $0.view.facing < $1.view.facing }), best.view.facing > 0.3 else {
                message = "No photo shows this place directly."
                return
            }
            center = best.view.pixel
            pixelsPerMillimetre = best.view.pixelsPerMillimetre
            photo = try await store.photo(best.index, of: scan)
        } catch {
            message = error.localizedDescription
        }
    }
}
