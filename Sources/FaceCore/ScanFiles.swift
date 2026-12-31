import Foundation

public enum ScanFiles {
    /// All UserDefaults / @AppStorage keys owned by Face Scan, cleared on full reset.
    public static let preferenceKeys: [String] = [
        "referencePeople",
        "planFocuses",
        "careHabits",
        "cardCheck",
        "glassesLens",
        "glassesBridge",
        "glassesArm",
        "glassesWidth",
        "glassesShape",
        "glassesRim",
        "glassesColor",
        "glassesFaceLookChoice",
        "glassesLensColor",
        "hairStyle",
        "beardStyle",
        "hairColor"
    ]

    /// Names of files that belong to a scan without an info file, after a save or a delete that stopped halfway.
    /// A damaged info file still counts, so its scan is never removed here.
    public static func leftovers(_ names: [String]) -> [String] {
        func scan(_ name: String) -> String { String(name.prefix { $0 != "." }) }
        let known = Set(names.filter { $0.hasSuffix(".json") }.map(scan))
        return names.filter { UUID(uuidString: scan($0)) != nil && !known.contains(scan($0)) }
    }

    /// True when a file or directory name in the Scans folder belongs to a scan (UUID prefix), rather than `person.facts` or `goal.facts`.
    public static func isScanFile(_ name: String) -> Bool {
        let base = String(name.prefix { $0 != "." })
        return UUID(uuidString: base) != nil
    }

    /// True when a file is a cached report (`<uuid>.reportN`) that can be safely removed and recomputed.
    public static func isCachedReport(_ name: String) -> Bool {
        guard isScanFile(name), let dot = name.firstIndex(of: ".") else { return false }
        return name[name.index(after: dot)...].hasPrefix("report")
    }

    /// Total byte size of regular files inside a file or directory URL. Returns 0 if the path does not exist.
    public static func directoryBytes(at url: URL, fileManager: FileManager = .default) -> Int64 {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return Int64(size)
        }
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    /// Removes matching entries directly inside `directory`, leaving `directory` itself intact.
    public static func removeContents(of directory: URL, matching: (String) -> Bool = { _ in true },
                                      fileManager: FileManager = .default) throws {
        guard fileManager.fileExists(atPath: directory.path) else { return }
        let items = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for item in items where matching(item.lastPathComponent) {
            try fileManager.removeItem(at: item)
        }
    }
}
