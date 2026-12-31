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

    @Test func classifiesScanFilesCachedReportsAndPreferenceKeys() {
        let id = UUID().uuidString
        #expect(ScanFiles.isScanFile("\(id).json"))
        #expect(ScanFiles.isScanFile("\(id).mesh"))
        #expect(ScanFiles.isScanFile("\(id).report4"))
        #expect(ScanFiles.isScanFile(id))
        #expect(!ScanFiles.isScanFile("person.facts"))
        #expect(!ScanFiles.isScanFile("goal.facts"))

        #expect(ScanFiles.isCachedReport("\(id).report4"))
        #expect(ScanFiles.isCachedReport("\(id).report3"))
        #expect(!ScanFiles.isCachedReport("\(id).json"))
        #expect(!ScanFiles.isCachedReport("\(id).mesh"))
        #expect(!ScanFiles.isCachedReport("person.facts"))

        #expect(Set(ScanFiles.preferenceKeys).count == ScanFiles.preferenceKeys.count)
        #expect(ScanFiles.preferenceKeys.contains("careHabits"))
        #expect(ScanFiles.preferenceKeys.contains("planFocuses"))
        #expect(ScanFiles.preferenceKeys.contains("cardCheck"))
        #expect(ScanFiles.preferenceKeys.contains("referencePeople"))
    }

    @Test func directoryBytesAndRemoveContentsCleanSelectivelyAndFully() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: "ScanFilesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let id = UUID().uuidString
        let photoDir = dir.appending(path: id, directoryHint: .isDirectory)
        try fm.createDirectory(at: photoDir, withIntermediateDirectories: true)

        try Data(repeating: 1, count: 120).write(to: dir.appending(path: "\(id).json"))
        try Data(repeating: 2, count: 300).write(to: dir.appending(path: "\(id).report4"))
        try Data(repeating: 3, count: 500).write(to: photoDir.appending(path: "photo-0.jpg"))
        try Data(repeating: 4, count: 80).write(to: dir.appending(path: "person.facts"))

        #expect(ScanFiles.directoryBytes(at: dir) == 1000)

        // Step 1: clean cached reports only — scan files & person.facts remain intact.
        try ScanFiles.removeContents(of: dir, matching: ScanFiles.isCachedReport)
        #expect(ScanFiles.directoryBytes(at: dir) == 700)
        #expect(fm.fileExists(atPath: dir.appending(path: "\(id).json").path))
        #expect(!fm.fileExists(atPath: dir.appending(path: "\(id).report4").path))

        // Step 2: delete all scans only — person.facts stays.
        try ScanFiles.removeContents(of: dir, matching: ScanFiles.isScanFile)
        #expect(ScanFiles.directoryBytes(at: dir) == 80)
        #expect(fm.fileExists(atPath: dir.appending(path: "person.facts").path))
        #expect(!fm.fileExists(atPath: photoDir.path))

        // Step 3: full reset removes everything inside dir while keeping dir itself.
        try ScanFiles.removeContents(of: dir)
        #expect(ScanFiles.directoryBytes(at: dir) == 0)
        #expect(fm.fileExists(atPath: dir.path))
    }
}
