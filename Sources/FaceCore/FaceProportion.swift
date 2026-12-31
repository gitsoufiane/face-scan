import Foundation

/// How long and how narrow the face is, in percent of its width at the cheeks.
///
/// There are no names such as "long" or "medium" here. Their published limits belong to a face height from the bone joint of the nose
/// and to a width at the cheekbones. The app measures between other points, so a name could be wrong.
public struct FaceProportion: Sendable, Equatable {
    public let height: Float
    public let margin: Float
    /// Width at the mouth. A small number means that the face becomes narrow toward the chin.
    public let lowerWidth: Float?

    public init?(_ estimates: [MeasurementKind: Estimate]) {
        guard let high = estimates[.faceHeight], let width = estimates[.faceWidth], high.value > 0, width.value > 0 else { return nil }
        height = high.value / width.value * 100
        let a = high.margin / high.value, b = width.margin / width.value
        margin = height * (a * a + b * b).squareRoot()
        lowerWidth = estimates[.jawWidth].map { $0.value / width.value * 100 }
    }
}
