import Testing
@testable import FaceCore

@Suite struct DeviceFeatureTests {
    private var best: DeviceFacts {
        var facts = DeviceFacts()
        facts.hasDepthCamera = true
        facts.cameraAccess = .allowed
        facts.followsTurnedHead = true
        facts.photoPixels = 4032 * 3024
        facts.holdsBrightness = true
        facts.freeBytes = 50_000_000_000
        facts.refreshRate = 120
        facts.recognizesHair = true
        return facts
    }

    private func usable(_ change: (inout DeviceFacts) -> Void) -> Set<DeviceFeature> {
        var facts = best
        change(&facts)
        return Set(DeviceFeature.allCases.filter { $0.isUsable(facts) })
    }

    @Test func bestDeviceUnlocksEverything() {
        #expect(usable { _ in } == Set(DeviceFeature.allCases))
    }

    @Test func withoutDepthCameraOnlyTheViewerWorks() {
        #expect(usable { $0.hasDepthCamera = false } == [.motion])
        #expect(usable { $0 = DeviceFacts() } == [.motion])
    }

    @Test func oneMissingPartLocksOnlyItsOwnFeature() {
        #expect(usable { $0.followsTurnedHead = false } == [.faceScan, .skin, .color, .motion, .hair])
        #expect(usable { $0.photoPixels = 0 } == [.faceScan, .sides, .color, .motion, .hair])
        #expect(!usable { $0.recognizesHair = false }.contains(.hair))
        #expect(!usable { $0.recognizesHair = nil }.contains(.hair))
        #expect(!usable { $0.cameraAccess = .refused }.contains(.faceScan))
    }

    @Test func fullStorageLocksTheScanAndUnknownStorageDoesNot() {
        #expect(!usable { $0.freeBytes = DeviceFeature.neededBytes - 1 }.contains(.faceScan))
        #expect(usable { $0.freeBytes = DeviceFeature.neededBytes }.contains(.faceScan))
        #expect(usable { $0.freeBytes = nil }.contains(.faceScan))
    }

    @Test func weakerPartsLimitButDoNotLock() {
        var facts = best
        facts.photoPixels = 2016 * 1512
        facts.isTooHot = true
        facts.holdsBrightness = false
        facts.isLowPower = true
        for feature in [DeviceFeature.faceScan, .skin, .color, .motion] {
            guard case .limited = feature.status(facts) else { Issue.record("\(feature) is not limited"); continue }
            #expect(feature.isUsable(facts))
        }
    }
}
