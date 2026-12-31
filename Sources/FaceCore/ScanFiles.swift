import Foundation

public enum ScanFiles {
    /// Names of files that belong to a scan without an info file, after a save or a delete that stopped halfway.
    /// A damaged info file still counts, so its scan is never removed here.
    public static func leftovers(_ names: [String]) -> [String] {
        func scan(_ name: String) -> String { String(name.prefix { $0 != "." }) }
        let known = Set(names.filter { $0.hasSuffix(".json") }.map(scan))
        return names.filter { UUID(uuidString: scan($0)) != nil && !known.contains(scan($0)) }
    }
}
