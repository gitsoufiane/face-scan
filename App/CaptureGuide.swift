import FaceCore
import SwiftUI

/// Live help during a scan: where the head points, how far the phone is, and what blocks the next image.
struct CaptureGuide<Preview: View>: View {
    let guidance: Guidance
    let current: HeadPosition?
    let isCapturing: Bool
    /// The images are taken, but the area needs a stronger turn.
    let needsMoreAngle: Bool
    /// Saved lighting from the most recent scan, used to keep skin lighting consistent.
    var previousLight: ScanLight? = nil
    /// Share of a position that is done, from 0 to 1.
    let fraction: (HeadPosition) -> Double
    @ViewBuilder let preview: Preview

    private let size: CGFloat = 300

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text((needsMoreAngle ? current?.moreInstruction : current?.instruction) ?? "").font(.title2.bold())
                Text(status)
                    .font(.headline)
                    .foregroundStyle(isCapturing ? .green : guidance.problem == nil ? Color.secondary : .orange)
            }
            .multilineTextAlignment(.center)
            .frame(minHeight: 90)
            .padding(.top, 56)

            preview
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay { Circle().stroke(isCapturing ? .green : .white.opacity(0.3), lineWidth: 6) }
                .overlay { angleMap }

            distanceBar
            checks
            if guidance.faceVisible, guidance.lightLumens != nil || guidance.lightKelvin != nil {
                let match = ScanLight.liveMatch(currentKelvin: guidance.lightKelvin, currentLumens: guidance.lightLumens, previous: previousLight)
                Label(match.text, systemImage: match.isGood ? "sun.max.fill" : "exclamationmark.triangle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(match.isGood ? .green : .orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: .capsule)
            }
            Spacer(minLength: 0)
        }
        .padding()
    }

    private var status: String {
        if let problem = guidance.problem { return problem }
        if needsMoreAngle, let current, !isCapturing || guidance.position == current { return "Part of this area is not measured yet" }
        if isCapturing { return guidance.isDark ? "Scanning. More light gives clearer photos" : "Scanning. Hold still" }
        return "Move the white dot to the yellow ring"
    }

    /// Mirrors the head like the preview: a turn to the person's right moves the dot to the right.
    private func offset(_ degrees: SIMD2<Float>) -> CGSize {
        let scale = size / 2 / 64
        let limit = size / 2
        return CGSize(width: min(max(CGFloat(degrees.x) * scale, -limit), limit),
                      height: min(max(CGFloat(degrees.y) * scale * 1.45, -limit), limit))
    }

    private var angleMap: some View {
        ZStack {
            ForEach(HeadPosition.allCases) { position in
                let share = fraction(position)
                ZStack {
                    Circle().fill(.black.opacity(0.35))
                    Circle().stroke(position == current ? .yellow : .white.opacity(0.5), lineWidth: position == current ? 4 : 2)
                    Circle().trim(from: 0, to: share)
                        .stroke(.green, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if share >= 1 {
                        Image(systemName: "checkmark").bold().foregroundStyle(.green)
                    }
                }
                .frame(width: 34, height: 34)
                .offset(offset(position.target))
            }
            if guidance.faceVisible {
                Circle().fill(.white).frame(width: 16, height: 16).shadow(radius: 4)
                    .offset(offset([guidance.yaw, guidance.pitch]))
            }
        }
        .accessibilityHidden(true)
    }

    private var distanceBar: some View {
        let low: Float = 0.15, high: Float = 0.60
        func place(_ d: Float) -> CGFloat { CGFloat((min(max(d, low), high) - low) / (high - low)) }
        return VStack(spacing: 6) {
            HStack {
                Text("Too close")
                Spacer()
                Text(guidance.faceVisible ? "\(Int((guidance.distance * 100).rounded())) cm" : "-- cm")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(guidance.faceVisible && guidance.distanceIsGood ? .green : .orange)
                Spacer()
                Text("Too far")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            GeometryReader { area in
                let good = Guidance.goodDistance
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(.green.opacity(0.6))
                        .frame(width: area.size.width * (place(good.upperBound) - place(good.lowerBound)))
                        .offset(x: area.size.width * place(good.lowerBound))
                    if guidance.faceVisible {
                        Circle().fill(.white).frame(width: 20, height: 20)
                            .offset(x: area.size.width * place(guidance.distance) - 10)
                    }
                }
            }
            .frame(height: 10)
        }
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
    }

    private var checks: some View {
        HStack {
            check("Distance", guidance.distanceIsGood)
            check("Centered", guidance.isCentered)
            check("Still", guidance.isStill)
            check("Relaxed", guidance.isRelaxed)
        }
    }

    private func check(_ name: String, _ passes: Bool) -> some View {
        let ok = guidance.faceVisible && passes
        return VStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? .green : .orange)
            Text(name).font(.caption)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(ok ? "Good" : "Not ready")
    }
}

/// Live help while the head turns away. The person mostly hears the voice, so the screen stays simple.
struct SideGuide<Preview: View>: View {
    let path: SidePath
    let problem: String?
    let onSkip: () -> Void
    @ViewBuilder let preview: Preview

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text(path.instruction).font(.title2.bold())
                Text(problem ?? "Follow the voice. You do not need to see the screen")
                    .font(.headline)
                    .foregroundStyle(problem == nil ? .green : .orange)
            }
            .multilineTextAlignment(.center)
            .frame(minHeight: 120)
            .padding(.top, 56)
            preview.frame(width: 300, height: 300).clipShape(Circle())
                .overlay { Circle().stroke(problem == nil ? .green : .white.opacity(0.3), lineWidth: 6) }
            side("Left side", .left)
            side("Right side", .right)
            side("Top", .top)
            side("Back", .back)
            Spacer(minLength: 0)
            Button("Finish without the rest", action: onSkip).buttonStyle(.bordered).controlSize(.large)
        }
        .padding()
    }

    private func side(_ name: String, _ side: SidePath.Side) -> some View {
        let share = path.fraction(side)
        return HStack(spacing: 12) {
            Text(name).font(.headline).foregroundStyle(path.current == side ? .yellow : .primary).frame(width: 96, alignment: .leading)
            ProgressView(value: share).tint(.green)
            Image(systemName: share >= 1 ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(share >= 1 ? .green : .secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(share.formatted(.percent.precision(.fractionLength(0))))
    }
}

#if targetEnvironment(simulator)
extension CaptureGuide where Preview == Color {
    /// Fixed values to check the layout, because the simulator has no depth camera.
    static var sample: some View {
        var state = Guidance()
        state.faceVisible = true
        state.yaw = -14
        state.pitch = 4
        state.distance = 0.52
        state.isCentered = true
        state.isStill = true
        state.isRelaxed = true
        return CaptureGuide(guidance: state, current: .right, isCapturing: false, needsMoreAngle: false,
                            fraction: { $0 == .front ? 1 : $0 == .left ? 0.5 : 0 }) { Color.gray }
    }
}

extension SideGuide where Preview == Color {
    static var sample: some View {
        var path = SidePath()
        for yaw in [Float(0), 60, 100, 125, 60, 0, -60, -122, 0] { _ = path.update(yaw: yaw) }
        for pitch in [Float(40), 80] { _ = path.update(yaw: 0, pitch: pitch) }
        _ = path.update(yaw: 180, pitch: 70)
        return SideGuide(path: path, problem: nil, onSkip: {}) { Color.gray }
    }
}
#endif
