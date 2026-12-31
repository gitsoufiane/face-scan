import CoreGraphics
import Foundation

/// Room lighting recorded at scan time (or sampled from the saved front photo for earlier scans).
/// Used to warn when two before/after skin comparisons were taken under very different light.
public struct ScanLight: Codable, Sendable, Equatable, Hashable {
    /// ARKit estimated ambient color temperature in Kelvin (e.g. ~2700 K warm lamp, ~5500 K neutral daylight).
    public let kelvin: Double?
    /// ARKit estimated ambient intensity in lumens (roughly 1000 = bright indoor light).
    public let lumens: Double?
    /// Mean center-face luminance (0...1) sampled from the saved front photo.
    public let photoBrightness: Double?
    /// Center-face log(red / blue) warmth ratio sampled from the saved front photo.
    public let photoWarmth: Double?

    public init(kelvin: Double? = nil, lumens: Double? = nil, photoBrightness: Double? = nil, photoWarmth: Double? = nil) {
        self.kelvin = kelvin
        self.lumens = lumens
        self.photoBrightness = photoBrightness
        self.photoWarmth = photoWarmth
    }

    public var hasSensorData: Bool { kelvin != nil || lumens != nil }
    public var hasPhotoData: Bool { photoBrightness != nil || photoWarmth != nil }

    /// Combines ARKit sensor lighting with photo-sampled brightness/warmth so new and legacy scans stay comparable.
    public func merging(_ other: ScanLight?) -> ScanLight {
        guard let other else { return self }
        return ScanLight(
            kelvin: kelvin ?? other.kelvin,
            lumens: lumens ?? other.lumens,
            photoBrightness: photoBrightness ?? other.photoBrightness,
            photoWarmth: photoWarmth ?? other.photoWarmth
        )
    }

    public enum Advice: Sendable, Equatable {
        case good
        case dim
        case veryWarm
        case veryCool

        public var label: String {
            switch self {
            case .good: "Good, even light"
            case .dim: "Dim light — face a window"
            case .veryWarm: "Warm yellow light — neutral daylight is better"
            case .veryCool: "Cool blue light — neutral daylight is better"
            }
        }

        public var isGood: Bool { self == .good }
    }

    /// Evaluates live capture lighting from ARKit's light estimate.
    public static func evaluate(kelvin: Double?, lumens: Double?) -> Advice {
        if let lumens, lumens < 350 { return .dim }
        if let kelvin {
            if kelvin < 3200 { return .veryWarm }
            if kelvin > 7200 { return .veryCool }
        }
        return .good
    }

    /// Evaluates a saved `ScanLight` (sensor or photo fallback). Returns nil if no lighting metrics exist.
    public static func evaluate(_ light: ScanLight?) -> Advice? {
        guard let light else { return nil }
        if light.hasSensorData {
            return evaluate(kelvin: light.kelvin, lumens: light.lumens)
        }
        if let b = light.photoBrightness {
            if b < 0.22 { return .dim }
            if let w = light.photoWarmth {
                if w > 0.72 { return .veryWarm }
                if w < -0.15 { return .veryCool }
            }
            return .good
        }
        return nil
    }

    /// Compares live capture lighting against a previous scan's saved lighting so repeat scans stay consistent.
    public static func liveMatch(currentKelvin: Double?, currentLumens: Double?, previous: ScanLight?) -> (text: String, isGood: Bool) {
        let base = evaluate(kelvin: currentKelvin, lumens: currentLumens)
        if !base.isGood { return (base.label, false) }
        guard let previous else { return (base.label, true) }
        if let nowK = currentKelvin, let oldK = previous.kelvin {
            let diff = nowK - oldK
            if abs(diff) > 850 {
                return (diff < 0 ? "Warmer light than last scan" : "Cooler light than last scan", false)
            }
        }
        if let nowL = currentLumens, let oldL = previous.lumens, oldL > 100 {
            let ratio = nowL / oldL
            if ratio < 0.6 { return ("Dimmer than last scan", false) }
            if ratio > 1.65 { return ("Brighter than last scan", false) }
        }
        if previous.kelvin != nil || previous.lumens != nil {
            return ("Light matches last scan", true)
        }
        return (base.label, true)
    }

    public struct Comparison: Sendable, Equatable {
        public enum Match: String, Sendable, Equatable { case good, caution, mismatch }
        public let match: Match
        public let headline: String
        public let detail: String
    }

    /// Evaluates whether two scans have comparable lighting and time of day for fair visual skin comparison.
    public static func compare(newer: ScanLight?, older: ScanLight?, newerDate: Date, olderDate: Date,
                               calendar: Calendar = .current) -> Comparison {
        var issues: [String] = []
        var severe = false
        var comparedLighting = false

        if let nk = newer?.kelvin, let ok = older?.kelvin {
            comparedLighting = true
            let delta = abs(nk - ok)
            if delta >= 1100 {
                severe = true
                issues.append(nk < ok ? "much warmer light" : "much cooler light")
            } else if delta >= 650 {
                issues.append(nk < ok ? "warmer light" : "cooler light")
            }
        } else if let nw = newer?.photoWarmth, let ow = older?.photoWarmth {
            comparedLighting = true
            let delta = abs(nw - ow)
            if delta >= 0.16 {
                severe = true
                issues.append(nw > ow ? "much warmer color tint" : "much cooler color tint")
            } else if delta >= 0.09 {
                issues.append(nw > ow ? "warmer color tint" : "cooler color tint")
            }
        }

        if let nl = newer?.lumens, let ol = older?.lumens, min(nl, ol) > 50 {
            comparedLighting = true
            let ratio = max(nl, ol) / min(nl, ol)
            if ratio >= 1.8 {
                severe = true
                issues.append(nl > ol ? "much brighter light" : "much dimmer light")
            } else if ratio >= 1.35 {
                issues.append(nl > ol ? "brighter light" : "dimmer light")
            }
        } else if let nb = newer?.photoBrightness, let ob = older?.photoBrightness {
            comparedLighting = true
            let delta = abs(nb - ob)
            if delta >= 0.16 {
                severe = true
                issues.append(nb > ob ? "much brighter exposure" : "much dimmer exposure")
            } else if delta >= 0.09 {
                issues.append(nb > ob ? "brighter exposure" : "dimmer exposure")
            }
        }

        let hoursApart = clockHoursApart(newerDate, olderDate, calendar: calendar)
        if hoursApart >= 3.5 {
            issues.append("\(Int(hoursApart.rounded()))h different time of day")
        }

        if !comparedLighting {
            let timeNote = issues.isEmpty ? "" : " (\(issues.joined(separator: ", ")))"
            return Comparison(
                match: .caution,
                headline: "Lighting could not be verified",
                detail: "Room light was not recorded for both scans\(timeNote). Compare photos in matching daylight."
            )
        }
        if issues.isEmpty {
            return Comparison(
                match: .good,
                headline: "Lighting & time match well",
                detail: "Good conditions for visual skin comparison."
            )
        }
        let joined = issues.joined(separator: ", ")
        if severe {
            return Comparison(
                match: .mismatch,
                headline: "Different lighting between scans",
                detail: "Detected \(joined). Apparent skin tone changes may come from room light."
            )
        }
        return Comparison(
            match: .caution,
            headline: "Slight shift in lighting or time",
            detail: "Detected \(joined). Compare broad patterns rather than subtle color."
        )
    }

    /// Circular time-of-day difference in hours (0...12), e.g., 23:00 vs 01:00 = 2 hours.
    public static func clockHoursApart(_ a: Date, _ b: Date, calendar: Calendar = .current) -> Double {
        func minutes(_ d: Date) -> Double {
            let c = calendar.dateComponents([.hour, .minute], from: d)
            return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
        }
        let diff = abs(minutes(a) - minutes(b))
        return min(diff, 1440 - diff) / 60.0
    }

    /// Fast center-face brightness and color-warmth sampler for saved front photos (works on existing scans too).
    public static func fromPhoto(_ image: CGImage) -> ScanLight? {
        let size = 32
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // Draw the central 50% crop (mostly the face) into a 32x32 sample grid.
        let crop = CGRect(x: image.width / 4, y: image.height / 4, width: max(1, image.width / 2), height: max(1, image.height / 2))
        guard let sub = image.cropping(to: crop) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(sub, in: CGRect(x: 0, y: 0, width: size, height: size))

        var sumLuma = 0.0, sumWarmth = 0.0, count = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if luma < 0.06 || luma > 0.96 { continue }
            sumLuma += luma
            sumWarmth += log(max(r, 0.02) / max(b, 0.02))
            count += 1
        }
        guard count >= 20 else { return nil }
        return ScanLight(photoBrightness: sumLuma / count, photoWarmth: sumWarmth / count)
    }
}
