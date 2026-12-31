import Foundation

/// What the app found when it checked the device.
public struct DeviceFacts: Sendable, Equatable {
    public enum CameraAccess: Sendable { case allowed, notAsked, refused }

    public var hasDepthCamera = false
    public var cameraAccess = CameraAccess.notAsked
    /// The back camera follows the phone while the face is out of view.
    public var followsTurnedHead = false
    /// Pixels of the largest photo during a scan.
    public var photoPixels = 0
    public var holdsBrightness = false
    /// Nil when iOS does not tell.
    public var freeBytes: Int64?
    public var refreshRate = 60
    public var isLowPower = false
    public var isTooHot = false
    /// Nil before the camera may be used.
    public var recognizesHair: Bool?

    public init() {}
}

public enum DeviceFeature: String, CaseIterable, Identifiable, Sendable {
    case faceScan, sides, skin, color, motion, hair
    public var id: Self { self }

    public enum Status: Sendable, Equatable {
        case on(String)
        /// Works, but not at its best.
        case limited(String)
        case locked(String)
    }

    /// Enough for one scan with its photos and models.
    public static let neededBytes: Int64 = 300_000_000

    public func status(_ facts: DeviceFacts) -> Status {
        switch self {
        case .faceScan:
            if !facts.hasDepthCamera { return .locked("This device has no Face ID depth camera. You can still open saved scans.") }
            if facts.cameraAccess == .refused { return .locked("Camera access is off. Turn it on in Settings.") }
            if let free = facts.freeBytes, free < Self.neededBytes { return .locked("The storage is almost full. Free \(Self.neededBytes / 1_000_000) MB, then scan.") }
            if facts.isTooHot { return .limited("The iPhone is hot, so the camera can become slow. Let it cool down first.") }
            return .on("The depth camera measures your face.")
        case .sides:
            if !facts.hasDepthCamera { return .locked("Needs the Face ID depth camera.") }
            return facts.followsTurnedHead ? .on("Your ears and hair can be scanned when you turn away.")
                : .locked("This iPhone cannot follow your head when you turn away. The scan ends after the face.")
        case .skin:
            if !facts.hasDepthCamera { return .locked("Needs the Face ID depth camera.") }
            let millions = Int((Double(facts.photoPixels) / 1_000_000).rounded())
            if facts.photoPixels == 0 { return .locked("This iPhone takes no photos during a scan. You see the shape only.") }
            return millions >= 10 ? .on("Photos with \(millions) million pixels show redness, spots and fine lines.")
                : .limited("Photos have only \(millions) million pixels. Redness and spots work. Fine lines are less clear.")
        case .color:
            if !facts.hasDepthCamera { return .locked("Needs the Face ID depth camera.") }
            return facts.holdsBrightness ? .on("Brightness and color stay the same during a scan.")
                : .limited("The camera changes its brightness during a scan. Use even light.")
        case .motion:
            if facts.refreshRate <= 60 { return .on("The model moves at \(facts.refreshRate) images per second, the maximum of this screen.") }
            return facts.isLowPower ? .limited("Low Power Mode limits the screen to 60 images per second.")
                : .on("The model can move at up to \(facts.refreshRate) images per second.")
        case .hair:
            guard facts.hasDepthCamera else { return .locked("Needs the Face ID depth camera.") }
            guard let found = facts.recognizesHair else { return .locked("Not checked yet. The app needs camera access first.") }
            return found ? .on("One extra photo at the end of a scan keeps brows, beard and eyes out of the skin maps.")
                : .locked("This iPhone cannot separate hair from skin, so a beard shows as dark spots.")
        }
    }

    public func isUsable(_ facts: DeviceFacts) -> Bool {
        switch status(facts) {
        case .on, .limited: true
        case .locked: false
        }
    }
}
