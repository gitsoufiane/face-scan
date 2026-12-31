import Foundation
import Testing
@testable import FaceCore

struct ScanFilesTests {
    @Test func onlyFilesWithoutAnInfoFileAreLeftovers() {
        let kept = UUID().uuidString, lost = UUID().uuidString
        let names = ["\(kept).json", "\(kept).mesh", kept, "\(kept).report3", "\(lost).mesh", lost, "\(lost).report3", "person.facts", "goal.facts", ".DS_Store"]
        #expect(Set(ScanFiles.leftovers(names)) == ["\(lost).mesh", lost, "\(lost).report3"])
        #expect(ScanFiles.leftovers([]).isEmpty)
    }
}
