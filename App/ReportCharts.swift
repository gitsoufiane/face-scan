import FaceCore
import simd
import SwiftUI

extension MeasurementKind {
    /// Values around zero need a plus sign.
    private var isSigned: Bool { group == .balance || [.upperLip, .lowerLip, .leftEyeTilt, .rightEyeTilt].contains(self) }

    func text(_ value: Float, signed: Bool? = nil) -> String {
        let shown = display(value)
        // Avoids "-0.0" and "+0.0".
        let isZero = abs(shown) < 0.05
        return String(format: "%\(!isZero && signed ?? isSigned ? "+" : "").1f\(isAngle ? "°" : " mm")", isZero ? 0 : shown)
    }

    /// Millimetres or degrees.
    func display(_ value: Float) -> Double { Double(isAngle ? value : value * 1000) }
}

struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title { Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader) }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
    }
}

/// The range of the study group as a gray band, with the measured value and its margin on top.
struct RangeBar: View {
    let kind: MeasurementKind
    let estimate: Estimate
    let range: ClosedRange<Float>
    var showsNumbers = false

    var body: some View {
        let width = range.upperBound - range.lowerBound
        let low = min(range.lowerBound - width * 0.3, estimate.value - estimate.margin - width * 0.05)
        let high = max(range.upperBound + width * 0.3, estimate.value + estimate.margin + width * 0.05)
        VStack(spacing: 4) {
            Canvas { context, size in
                func x(_ v: Float) -> CGFloat { CGFloat((v - low) / (high - low)) * size.width }
                let middle = size.height / 2
                func bar(_ a: Float, _ b: Float, _ height: CGFloat, _ color: Color) {
                    let rect = CGRect(x: x(a), y: middle - height / 2, width: max(x(b) - x(a), 2), height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: height / 2), with: .color(color))
                }
                bar(low, high, 3, Color(.tertiarySystemFill))
                bar(range.lowerBound, range.upperBound, 10, Color(.systemGray3))
                bar(estimate.value - estimate.margin, estimate.value + estimate.margin, 4, .accentColor.opacity(0.6))
                let dot = CGRect(x: x(estimate.value) - 6, y: middle - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(Color(.secondarySystemBackground)))
                context.fill(Path(ellipseIn: dot), with: .color(.accentColor))
            }
            .frame(height: 18)
            if showsNumbers {
                GeometryReader { area in
                    ForEach([range.lowerBound, range.upperBound], id: \.self) { v in
                        Text(kind.text(v)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .position(x: CGFloat((v - low) / (high - low)) * area.size.width, y: 8)
                    }
                }
                .frame(height: 16)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Range of most adults: \(kind.text(range.lowerBound)) to \(kind.text(range.upperBound)). You: \(kind.text(estimate.value))")
    }
}

/// How far one side is further out than the other. All bars of the report use the same scale.
struct BalanceBar: View {
    let kind: MeasurementKind
    let estimate: Estimate
    /// Millimetres at both ends.
    let limit: Double

    static func limit(_ estimates: [MeasurementKind: Estimate]) -> Double {
        let largest = estimates.filter { $0.key.group == .balance }.values.map { Double(abs($0.value) + $0.margin) * 1000 }.max() ?? 0
        return max(2, largest.rounded(.up))
    }

    var body: some View {
        Canvas { context, size in
            func x(_ v: Double) -> CGFloat { size.width * (0.5 + CGFloat(v / limit) / 2) }
            let middle = size.height / 2, value = kind.display(estimate.value), margin = kind.display(estimate.margin)
            for mark in stride(from: -limit, through: limit, by: 1) {
                context.fill(Path(CGRect(x: min(x(mark), size.width - 1), y: middle - 3, width: 1, height: 6)), with: .color(Color(.systemGray3)))
            }
            let bar = CGRect(x: min(x(0), x(value)), y: middle - 6, width: max(abs(x(value) - x(0)), 1), height: 12)
            context.fill(Path(roundedRect: bar, cornerRadius: 3), with: .color(estimate.isClearlyNotZero ? .accentColor : Color(.systemGray2)))
            var whisker = Path()
            whisker.addLines([CGPoint(x: x(value - margin), y: middle), CGPoint(x: x(value + margin), y: middle)])
            context.stroke(whisker, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            context.fill(Path(CGRect(x: x(0) - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(Color(.systemGray)))
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

/// How long and how narrow the face is, against its width at the cheeks.
struct ProportionRows: View {
    let proportion: FaceProportion

    var body: some View {
        VStack(spacing: 10) {
            Divider()
            LabeledContent("Height compared with width") { Text(percent(proportion.height)).monospacedDigit().bold() }
            if let lower = proportion.lowerWidth {
                LabeledContent("Mouth level compared with cheeks") { Text(percent(lower)).monospacedDigit().bold() }
                Text("Tracks lower-face fullness over time (Coetzee, 2010). Compare only with your own earlier scans at the same time of day.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(.primary)
    }

    private func percent(_ v: Float) -> String { "\(v.formatted(.number.precision(.fractionLength(0))))%" }
}

struct ProfileDrawing: View {
    let outline: FaceOutline
    var ink = Color.primary
    var accent = Color.accentColor

    var body: some View {
        Canvas { context, size in
            let ys = outline.line.map(\.x), zs = outline.line.map(\.y)
            guard let top = ys.max(), let bottom = ys.min(), let front = zs.max(), let back = zs.min(), top > bottom else { return }
            let scale = min((size.height - 20) / CGFloat(top - bottom), (size.width - 190) / CGFloat(max(front - back, 0.01)))
            // The face looks to the left. The names stand in front of it.
            let left = (size.width - CGFloat(front - back) * scale) / 2 + 40
            func place(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: left + CGFloat(front - p.y) * scale, y: 10 + CGFloat(top - p.x) * scale) }
            var guide = Path()
            guide.addLines([place(outline.noseTip), place(outline.chin)])
            context.stroke(guide, with: .color(accent), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            var path = Path()
            path.addLines(outline.line.map(place))
            context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            let names: [(String, SIMD2<Float>)] = [("Bridge", outline.noseBridge), ("Nose tip", outline.noseTip), ("Nose base", outline.noseBase), ("Upper lip", outline.upperLip),
                                                   ("Lower lip", outline.lowerLip), ("Chin", outline.chin), ("Lower edge", outline.chinBottom)]
            var lastY = -CGFloat.infinity
            for (name, point) in names {
                let p = place(point)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(accent))
                // Names keep a minimum distance, so they never overlap.
                let y = max(p.y, lastY + 17)
                lastY = y
                let label = CGPoint(x: 78, y: y)
                var line = Path()
                line.addLines([CGPoint(x: label.x + 4, y: y), CGPoint(x: p.x - 6, y: p.y)])
                context.stroke(line, with: .color(ink.opacity(0.25)), lineWidth: 1)
                context.draw(Text(name).font(.caption).foregroundStyle(ink.opacity(0.75)), at: label, anchor: .trailing)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Outline of the face from the side, with names for bridge, nose, lips and chin")
    }
}

/// The front photo with lines at the measured places.
struct PhotoFigure: View {
    let photo: CGImage
    /// Share of width and height, ordered as in `FaceReport.photoPoints`.
    let points: [SIMD2<Float>]

    var body: some View {
        // Shows the part from above the brows to below the chin.
        let xs = points.map(\.x), ys = points.map(\.y)
        let aspect = CGFloat(photo.width) / CGFloat(photo.height)
        let eyes = CGFloat((xs.max() ?? 1) - (xs.min() ?? 0)), middle = CGFloat((xs.max() ?? 1) + (xs.min() ?? 0)) / 2
        let width = min(eyes * 1.75, 1), height = min(width * aspect * 1.1, 1)
        let x0 = min(max(middle - width / 2, 0), 1 - width)
        let y0 = min(max(CGFloat((ys.max() ?? 1) + (ys.min() ?? 0)) / 2 - height * 0.5, 0), 1 - height)
        Canvas { context, size in
            func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - x0) / width * size.width, y: (y - y0) / height * size.height) }
            let start = place(0, 0), end = place(1, 1)
            context.draw(Image(decorative: photo, scale: 1), in: CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y))
            for (a, b) in [(0, 1), (2, 3), (6, 7), (4, 5)] {
                let p = place(CGFloat(points[a].x), CGFloat(points[a].y)), q = place(CGFloat(points[b].x), CGFloat(points[b].y))
                var line = Path()
                line.addLines([p, q])
                context.stroke(line, with: .color(.black.opacity(0.5)), lineWidth: 4)
                context.stroke(line, with: .color(.white), lineWidth: 2)
                for end in [p, q] {
                    context.fill(Path(ellipseIn: CGRect(x: end.x - 5, y: end.y - 5, width: 10, height: 10)), with: .color(.white))
                    context.fill(Path(ellipseIn: CGRect(x: end.x - 3.5, y: end.y - 3.5, width: 7, height: 7)), with: .color(.accentColor))
                }
            }
        }
        .aspectRatio(1 / 1.1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 22))
        .accessibilityElement()
        .accessibilityLabel("Your front photo with the measured points at eyes, nose and mouth")
    }
}
