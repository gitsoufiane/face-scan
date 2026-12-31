import FaceCore
import SceneKit
import Foundation
import ImageIO
import Observation

struct ScanInfo: Codable, Identifiable, Hashable {
    let id: UUID
    let date: Date
    let usedFrames: Int
    let rejectedFrames: Int
    /// Metres.
    let frameResidual: Float
    /// Absent in scans from the first app version, which still contain neck, hair and noise.
    var isCleaned: Bool?
    /// Number of stored photos. Absent in scans that show shape only.
    var photoCount: Int?
    /// True when the scan also has a model with hair, ears and neck.
    var hasHead: Bool?
    /// True when the bend of the lens was removed. Older scans can be up to 1 mm too large at the edge of the face.
    var isStraight: Bool?
    /// True when the skin maps leave out hair, brows and eyes.
    var hasSkinMask: Bool?
    /// Absent in older scans, which exchange left and right. They are corrected each time they are read.
    var hasRealSides: Bool?
    /// Written by the user, for example "Morning".
    var note: String?
    /// Kilograms, entered by the user.
    var weight: Double?
    /// Raw values of `ScanCondition`. Text, so that a name from another app version never makes the scan unreadable.
    var conditions: [String]?
    /// Room lighting measured during capture so visual skin comparisons stay fair.
    var light: ScanLight?

    var knownConditions: [ScanCondition] { (conditions ?? []).compactMap(ScanCondition.init) }
    var hasDetails: Bool { weight != nil || note != nil || !knownConditions.isEmpty }

    var hasPhotos: Bool { (photoCount ?? 0) > 0 }
    /// Sizes of two scans can be compared only when both were calculated in the same way.
    func isMeasured(like other: ScanInfo) -> Bool { (isStraight ?? false) == (other.isStraight ?? false) }
}

/// Scans made within one hour. Their average is more exact than one scan.
struct ScanSession: Identifiable, Hashable {
    static let length: TimeInterval = 3600
    /// Newest first.
    var scans: [ScanInfo]
    var id: UUID { scans[scans.count - 1].id }
    var date: Date { scans[scans.count - 1].date }
    /// One entry is enough for all scans of the session.
    var weight: Double? { scans.lazy.compactMap(\.weight).first }
    var conditions: Set<ScanCondition> { Set(scans.flatMap(\.knownConditions)) }
    /// False when nothing was entered, so nothing is known about that day.
    var hasDetails: Bool { scans.contains(where: \.hasDetails) }
}

enum ScanStoreError: LocalizedError {
    case damaged

    var errorDescription: String? { "This scan file is damaged and cannot be opened." }
}

/// Keeps scans only on this iPhone: encrypted while locked and excluded from backups.
@MainActor @Observable
final class ScanStore {
    private(set) var scans: [ScanInfo] = []
    private(set) var person = PersonFacts()
    private(set) var goal: GoalPlan?
    var errorMessage: String?
    private var reports: [UUID: FaceReport] = [:]
    private var thumbnails: [UUID: CGImage] = [:]
    private let folder = URL.applicationSupportDirectory.appending(path: "Scans", directoryHint: .isDirectory)

    init() {
        do {
            // Copies made for sharing are not needed after the app closes. Earlier versions stored them directly in the temporary folder.
            let temporary = try FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)
            for url in temporary where url.lastPathComponent.hasPrefix("face-scan-") { try Self.remove(url) }
            try Self.remove(Self.exports)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var url = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for file in files where file.pathExtension == "json" {
                // One damaged file must not hide the other scans.
                do { scans.append(try JSONDecoder().decode(ScanInfo.self, from: Data(contentsOf: file))) } catch {
                    errorMessage = "One saved scan could not be read: \(error.localizedDescription)"
                }
            }
            scans.sort { $0.date > $1.date }
            for name in ScanFiles.leftovers(files.map(\.lastPathComponent)) { try Self.remove(folder.appending(path: name)) }
            if FileManager.default.fileExists(atPath: personURL.path) {
                do { person = try JSONDecoder().decode(PersonFacts.self, from: Data(contentsOf: personURL)) } catch {
                    errorMessage = "The facts about you could not be read: \(error.localizedDescription)"
                }
            }
            if FileManager.default.fileExists(atPath: goalURL.path) {
                do { goal = try JSONDecoder().decode(GoalPlan.self, from: Data(contentsOf: goalURL)) } catch {
                    errorMessage = "Your goal could not be read: \(error.localizedDescription)"
                }
            }
            // Calculated by an earlier version. They are calculated again when needed.
            for file in files where file.pathExtension.hasPrefix("report") && file.pathExtension != "report\(FaceReport.version)" { try Self.remove(file) }
        } catch {
            errorMessage = "Saved scans could not be read: \(error.localizedDescription)"
        }
    }

    /// Not named .json, because every .json file here is a scan.
    private var personURL: URL { folder.appending(path: "person.facts") }

    func setPerson(_ facts: PersonFacts) {
        do {
            try JSONEncoder().encode(facts).write(to: personURL, options: [.atomic, .completeFileProtection])
            person = facts
        } catch { errorMessage = "The facts about you could not be saved: \(error.localizedDescription)" }
    }

    private var goalURL: URL { folder.appending(path: "goal.facts") }

    /// Nil ends the goal. The scans stay.
    func setGoal(_ plan: GoalPlan?) {
        do {
            if let plan { try JSONEncoder().encode(plan).write(to: goalURL, options: [.atomic, .completeFileProtection]) } else { try Self.remove(goalURL) }
            goal = plan
            updateReminder()
        } catch { errorMessage = "Your goal could not be saved: \(error.localizedDescription)" }
    }

    /// The session at the start of the goal. Nil when all its scans were deleted.
    var goalStart: ScanSession? { goal.flatMap { plan in sessions.first { $0.scans.contains { plan.startScans.contains($0.id) } } } }

    /// Later sessions that count for the goal, from old to new.
    var goalSessions: [ScanSession] {
        guard let goal, let start = goalStart else { return [] }
        let later = sessions.filter { $0.date > start.date && $0.scans[0].isMeasured(like: start.scans[0]) }, dates = Set(goal.counted(later.map(\.date)))
        return later.filter { dates.contains($0.date) }.reversed()
    }

    /// From the newest weight. Nil when age, height or weight is missing.
    var weightRange: PersonFacts.WeightRange? {
        person.weightRange(scans.lazy.compactMap(\.weight).first, in: Calendar.current.component(.year, from: .now))
    }

    /// Scans that the newest session still needs. Zero when it is complete, or when its hour is over.
    var missingScans: Int {
        guard let session = sessions.first, Date.now.timeIntervalSince(session.date) < ScanSession.length else { return 0 }
        return max(TrustCheck.scanCount - session.scans.count, 0)
    }

    /// Scans still needed only when the open session actually counts toward the active goal.
    var goalMissingScans: Int {
        guard let goal, let session = sessions.first, missingScans > 0,
              goal.tracksSession(at: session.date, among: goalSessions.map(\.date)) else { return 0 }
        return missingScans
    }

    var nextGoalScan: Date? { goal.map { $0.nextScan(after: goalSessions.map(\.date)) } }

    private func updateReminder() {
        guard let goal, goal.hasReminder, let next = nextGoalScan else { return GoalReminder.cancel() }
        Task {
            do { try await GoalReminder.schedule(next) } catch { errorMessage = "The reminder could not be set: \(error.localizedDescription)" }
        }
    }

    func lastWeight(before scan: ScanInfo) -> Double? { scans.first { $0.date < scan.date && $0.weight != nil }?.weight }

    private func meshURL(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).mesh") }
    private func reportURL(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).report\(FaceReport.version)") }
    private func infoURL(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }
    private func pictures(_ scan: ScanInfo) -> PictureFolder {
        PictureFolder(url: folder.appending(path: scan.id.uuidString, directoryHint: .isDirectory), isMirrored: scan.hasRealSides != true)
    }

    @discardableResult
    func save(_ scan: BuiltScan) async throws -> ScanInfo {
        let result = scan.reconstruction
        var info = ScanInfo(id: UUID(), date: .now, usedFrames: result.usedFrames, rejectedFrames: result.rejectedFrames,
                            frameResidual: result.frameResidual, isCleaned: true)
        info.photoCount = scan.texture == nil ? 0 : scan.photos.count
        info.hasHead = scan.headTexture != nil
        info.isStraight = scan.isStraight
        info.hasSkinMask = scan.hasSkinMask
        info.hasRealSides = true
        info.light = scan.light
        let final = info, mesh = meshURL(info.id), infoFile = infoURL(info.id), folder = pictures(info)
        do {
            try await Task.detached(priority: .userInitiated) {
                try result.mesh.encoded().write(to: mesh, options: [.atomic, .completeFileProtection])
                if let texture = scan.texture { try folder.write(texture, scan.photos) }
                if let head = result.head, let texture = scan.headTexture { try folder.write(head, texture) }
                // The info file is written last, so an interrupted save never appears in the list.
                try JSONEncoder().encode(final).write(to: infoFile, options: [.atomic, .completeFileProtection])
            }.value
        } catch {
            for url in [mesh, infoFile, folder.url] where FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
            throw error
        }
        scans.insert(info, at: 0)
        if goal != nil { updateReminder() }
        return info
    }

    /// Newest first. A session starts with its oldest scan and takes in everything during the next hour.
    var sessions: [ScanSession] {
        var result: [ScanSession] = []
        for scan in scans.reversed() {
            if let last = result.last, scan.date.timeIntervalSince(last.date) < ScanSession.length, scan.isMeasured(like: last.scans[0]) {
                result[result.count - 1].scans.insert(scan, at: 0)
            } else { result.append(ScanSession(scans: [scan])) }
        }
        return result.reversed()
    }

    func session(of scan: ScanInfo) -> ScanSession {
        sessions.first { $0.scans.contains { $0.id == scan.id } } ?? ScanSession(scans: [scan])
    }

    /// Measured once and then stored, because the search in the 12-megapixel photo takes time. Nil when nose and chin were not found.
    func report(for scan: ScanInfo) async throws -> FaceReport? {
        if let known = reports[scan.id] { return known }
        let url = reportURL(scan.id), pictures = pictures(scan), hasPhotos = scan.hasPhotos
        let stored = await Task.detached { () -> FaceReport? in
            // An unreadable copy is not an error: the scan is measured again.
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(FaceReport.self, from: data)
        }.value
        if let stored {
            reports[scan.id] = stored
            return stored
        }
        let mesh = try await mesh(for: scan)
        let found = try await Task.detached(priority: .userInitiated) { () -> FaceReport? in
            var photo: FrontPhoto?, others: [() throws -> FrontPhoto] = []
            if hasPhotos {
                let cameras = try pictures.readCameras()
                if let index = FrontPhoto.index(in: cameras) {
                    photo = FrontPhoto(image: try pictures.readPhoto(index), camera: cameras[index], index: index)
                }
                others = FrontPhoto.others(in: cameras).map { i in { FrontPhoto(image: try pictures.readPhoto(i), camera: cameras[i], index: i) } }
            }
            guard let report = mesh.report(photo: photo, others: others) else { return nil }
            if report.isFinal { try JSONEncoder().encode(report).write(to: url, options: [.atomic, .completeFileProtection]) }
            return report
        }.value
        // The scan can be deleted while it is measured.
        guard scans.contains(where: { $0.id == scan.id }) else {
            try Self.remove(url)
            return found
        }
        reports[scan.id] = found
        return found
    }

    /// The average of all scans in a session.
    func estimates(for session: ScanSession) async throws -> [MeasurementKind: Estimate] {
        var numbers: [MeasurementKind: [Float]] = [:]
        for scan in session.scans {
            for (kind, value) in try await report(for: scan)?.values ?? [:] { numbers[kind, default: []].append(value) }
        }
        return numbers.reduce(into: [:]) { $0[$1.key] = Estimate($1.key, $1.value) }
    }

    func glassesFit(for scan: ScanInfo) async throws -> GlassesFit? {
        guard let single = try await report(for: scan) else { return nil }
        // The eye corners differ by up to 3 mm between single scans, so the average of the session is used.
        let report = FaceReport(outline: single.outline, values: try await estimates(for: session(of: scan)).mapValues(\.value))
        let face = try await mesh(for: scan), folder = pictures(scan), hasHead = scan.hasHead == true
        return try await Task.detached(priority: .userInitiated) {
            GlassesFit(face: face, head: hasHead ? try folder.readHead() : nil, report: report)
        }.value
    }

    /// Everything that is needed to try hair on a scan. Nil when the head was not scanned far enough.
    func hairStudio(for scan: ScanInfo) async throws -> HairStudio? {
        guard scan.hasHead == true, let report = try await report(for: scan), let fit = try await glassesFit(for: scan) else { return nil }
        let folder = pictures(scan)
        return try await Task.detached(priority: .userInitiated) {
            let head = try folder.readHead()
            guard let base = HairBase(head: head, report: report, fit: fit) else { return nil }
            let image = try TexturePainter.read(folder.headColor), layout = try folder.headLayout(size: image.width)
            return HairStudio(base: base, head: head, headSurface: ModelSurface(.image(image, layout, isLit: false)),
                              baldSurface: ModelSurface(.image(image, layout.keeping(base.kept), isLit: false)))
        }.value
    }

    /// A small copy of the front photo.
    func thumbnail(for scan: ScanInfo) async -> CGImage? {
        guard scan.hasPhotos else { return nil }
        if let known = thumbnails[scan.id] { return known }
        let pictures = pictures(scan)
        let image = await Task.detached { () -> CGImage? in
            guard let cameras = try? pictures.readCameras(),
                  let index = FrontPhoto.index(in: cameras), let source = CGImageSourceCreateWithURL(pictures.photo(index) as CFURL, nil) else { return nil }
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary
            let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
            return pictures.isMirrored ? small?.mirrored() : small
        }.value
        thumbnails[scan.id] = image
        return image
    }

    func setDetails(weight: Double?, conditions: Set<ScanCondition>, note text: String, for scan: ScanInfo) {
        guard let i = scans.firstIndex(where: { $0.id == scan.id }) else { return }
        var changed = scans[i]
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        changed.note = note.isEmpty ? nil : note
        changed.weight = weight
        changed.conditions = conditions.isEmpty ? nil : ScanCondition.allCases.filter(conditions.contains).map(\.rawValue)
        do {
            try JSONEncoder().encode(changed).write(to: infoURL(scan.id), options: [.atomic, .completeFileProtection])
            scans[i] = changed
        } catch { errorMessage = "The details could not be saved: \(error.localizedDescription)" }
    }

    func mesh(for scan: ScanInfo) async throws -> FaceMesh {
        let url = meshURL(scan.id)
        let isCleaned = scan.isCleaned == true, isMirrored = scan.hasRealSides != true
        return try await Task.detached(priority: .userInitiated) {
            guard let mesh = FaceMesh(encoded: try Data(contentsOf: url)) else { throw ScanStoreError.damaged }
            let face = isCleaned ? mesh : mesh.cleanedFace()
            return isMirrored ? face.mirrored() : face
        }.value
    }

    /// The model with hair, ears and neck, with its own photo texture.
    func head(for scan: ScanInfo) async throws -> (mesh: FaceMesh, surface: ModelSurface) {
        let folder = pictures(scan)
        return try await Task.detached(priority: .userInitiated) {
            let mesh = try folder.readHead()
            let image = try TexturePainter.read(folder.headColor)
            return (mesh, ModelSurface(.image(image, try folder.headLayout(size: image.width), isLit: false)))
        }.value
    }

    func photoSurface(for scan: ScanInfo) async throws -> ModelSurface {
        let folder = pictures(scan)
        return try await Task.detached(priority: .userInitiated) {
            let image = try TexturePainter.read(folder.color)
            return ModelSurface(.image(image, try folder.layout(size: image.width), isLit: false))
        }.value
    }

    func skinSurface(_ map: SkinMap, for scan: ScanInfo) async throws -> ModelSurface {
        let folder = pictures(scan)
        return try await Task.detached(priority: .userInitiated) {
            let photo = try TexturePainter.read(folder.color)
            let image = try TexturePainter.paint(map, mapImage: TexturePainter.read(folder.map(map)), over: photo)
            return ModelSurface(.image(image, try folder.layout(size: image.width), isLit: false))
        }.value
    }

    func photoCameras(for scan: ScanInfo) throws -> [PhotoCamera] {
        try pictures(scan).readCameras()
    }

    func photo(_ index: Int, of scan: ScanInfo) async throws -> CGImage {
        let folder = pictures(scan)
        return try await Task.detached(priority: .userInitiated) { try folder.readPhoto(index) }.value
    }

    /// Returns saved capture lighting merged with front-photo brightness/warmth so new and older scans compare fairly.
    func light(for scan: ScanInfo) async -> ScanLight? {
        let saved = scan.light
        guard scan.hasPhotos else { return saved }
        if saved?.hasPhotoData == true { return saved }
        let folder = pictures(scan)
        let sampled = await Task.detached(priority: .utility) { () -> ScanLight? in
            guard let cameras = try? folder.readCameras(),
                  let index = FrontPhoto.index(in: cameras),
                  let image = try? folder.readPhoto(index) else { return nil }
            return ScanLight.fromPhoto(image)
        }.value
        return saved?.merging(sampled) ?? sampled
    }

    private static let exports = URL.temporaryDirectory.appending(path: "Exports", directoryHint: .isDirectory)

    private static func exportFolder(_ scan: ScanInfo) -> URL {
        exports.appending(path: "face-scan-\(scan.date.formatted(.iso8601.year().month().day()))-\(scan.id.uuidString.prefix(4))", directoryHint: .isDirectory)
    }

    /// Writes a file that is only used for sharing. It is removed at the next start of the app.
    func exportFile(_ name: String, _ data: Data) throws -> URL {
        try FileManager.default.createDirectory(at: Self.exports, withIntermediateDirectories: true)
        let url = Self.exports.appending(path: name)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    private static func remove(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Files for Blender and other 3D programs: the model, its material and its photo texture.
    func exportFiles(for scan: ScanInfo, mesh: FaceMesh) async throws -> [URL] {
        let source = pictures(scan), hasPhotos = scan.hasPhotos, target = Self.exportFolder(scan)
        let name = target.lastPathComponent
        let hasHead = scan.hasHead == true
        return try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let protection: Data.WritingOptions = [.atomic, .completeFileProtection]
            guard hasPhotos else {
                let model = target.appending(path: "\(name).obj")
                try Data(mesh.obj().utf8).write(to: model, options: protection)
                return [model]
            }
            func write(_ mesh: FaceMesh, _ image: URL, _ name: String, _ layout: (Int) throws -> TextureLayout) throws -> [URL] {
                let model = target.appending(path: "\(name).obj"), material = target.appending(path: "\(name).mtl")
                let picture = target.appending(path: "\(name).jpg"), data = try Data(contentsOf: image)
                guard let file = CGImageSourceCreateWithData(data as CFData, nil),
                      let facts = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
                      let size = facts[kCGImagePropertyPixelWidth] as? Int else { throw ImageError.unreadable }
                try data.write(to: picture, options: protection)
                try Data("newmtl skin\nKd 1 1 1\nmap_Kd \(name).jpg\n".utf8).write(to: material, options: protection)
                try Data(mesh.obj(layout: layout(size), materialFile: "\(name).mtl").utf8).write(to: model, options: protection)
                return [model, material, picture]
            }
            var files = try write(mesh, source.color, name, source.layout)
            if hasHead {
                files += try write(source.readHead(), source.headColor, "\(name)-head", source.headLayout)
            }
            return files
        }.value
    }

    /// This scan and up to two others made within a day of it, nearest in time first.
    func trustGroup(for scan: ScanInfo) -> [ScanInfo] {
        let near = scans.filter { $0.id != scan.id && abs($0.date.timeIntervalSince(scan.date)) < 86_400 }
            .sorted { abs($0.date.timeIntervalSince(scan.date)) < abs($1.date.timeIntervalSince(scan.date)) }
        return [scan] + near.prefix(2)
    }

    func delete(_ scan: ScanInfo) {
        do { try Self.remove(infoURL(scan.id)) } catch {
            errorMessage = "The scan could not be deleted: \(error.localizedDescription)"
            return
        }
        scans.removeAll { $0.id == scan.id }
        if goal != nil { updateReminder() }
        reports[scan.id] = nil
        thumbnails[scan.id] = nil
        // One file that cannot be removed must not keep the others.
        for url in [meshURL(scan.id), pictures(scan).url, reportURL(scan.id), Self.exportFolder(scan)] {
            do { try Self.remove(url) } catch {
                errorMessage = "Some files of this scan could not be deleted. The app tries again at its next start: \(error.localizedDescription)"
            }
        }
    }

    struct StorageSummary: Sendable, Equatable {
        let scansBytes: Int64
        let cacheBytes: Int64
        var totalBytes: Int64 { scansBytes + cacheBytes }
    }

    /// Computes local disk space used by saved scans and cleanable caches/exports.
    func storageSummary() async -> StorageSummary {
        let scansDir = folder
        let exportsDir = Self.exports
        let recordingDir = URL.cachesDirectory.appending(path: "Recording", directoryHint: .isDirectory)
        return await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var scansTotal: Int64 = 0
            var cacheTotal: Int64 = ScanFiles.directoryBytes(at: exportsDir, fileManager: fm)
                + ScanFiles.directoryBytes(at: recordingDir, fileManager: fm)
            if let tmpItems = try? fm.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil) {
                for item in tmpItems where item.lastPathComponent.hasPrefix("face-scan-") {
                    cacheTotal += ScanFiles.directoryBytes(at: item, fileManager: fm)
                }
            }
            if let items = try? fm.contentsOfDirectory(at: scansDir, includingPropertiesForKeys: nil) {
                for item in items {
                    let bytes = ScanFiles.directoryBytes(at: item, fileManager: fm)
                    if ScanFiles.isCachedReport(item.lastPathComponent) {
                        cacheTotal += bytes
                    } else {
                        scansTotal += bytes
                    }
                }
            }
            return StorageSummary(scansBytes: scansTotal, cacheBytes: cacheTotal)
        }.value
    }

    /// Removes temporary exports, trace recordings, and cached measurement reports without touching saved scans or settings.
    func cleanCache() {
        reports = [:]
        thumbnails = [:]
        ScanRecorder.removeOldRecording()
        do {
            try Self.remove(Self.exports)
            let temporary = try FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)
            for url in temporary where url.lastPathComponent.hasPrefix("face-scan-") { try Self.remove(url) }
            try ScanFiles.removeContents(of: folder, matching: ScanFiles.isCachedReport)
        } catch {
            errorMessage = "Some cached files could not be cleaned: \(error.localizedDescription)"
        }
    }

    /// Deletes all saved 3D scans, photos, cached reports, and the active goal/reminder while keeping profile and preferences.
    func deleteAllScans() {
        GoalReminder.cancel()
        ScanRecorder.removeOldRecording()
        scans = []
        goal = nil
        reports = [:]
        thumbnails = [:]
        do {
            try ScanFiles.removeContents(of: folder) { name in
                ScanFiles.isScanFile(name) || name == goalURL.lastPathComponent
            }
            try Self.remove(Self.exports)
            let temporary = try FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)
            for url in temporary where url.lastPathComponent.hasPrefix("face-scan-") { try Self.remove(url) }
        } catch {
            errorMessage = "Some scan files could not be deleted: \(error.localizedDescription)"
        }
    }

    /// Permanently erases all scans, photos, profile facts, goals, habits, camera calibration, exports, and app preferences.
    func resetAllData() {
        GoalReminder.cancel()
        ScanRecorder.removeOldRecording()
        scans = []
        person = PersonFacts()
        goal = nil
        reports = [:]
        thumbnails = [:]
        for key in ScanFiles.preferenceKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        do {
            try ScanFiles.removeContents(of: folder)
            try Self.remove(Self.exports)
            let temporary = try FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)
            for url in temporary where url.lastPathComponent.hasPrefix("face-scan-") { try Self.remove(url) }
        } catch {
            errorMessage = "Some data could not be removed: \(error.localizedDescription)"
        }
    }

    /// With `-trace`, writes the measurements of the newest scan to the console.
    func traceNewestReport() async {
        guard CommandLine.arguments.contains("-trace"), let scan = scans.first else { return }
        // All scans of one face on one day show the scan error of each size.
        for item in scans {
            guard let values = try? await self.report(for: item)?.values else { continue }
            FileHandle.standardError.write(Data("SIZE base \(item.date.timeIntervalSince1970) \(values.map { "\($0.key.rawValue)=\($0.value)" }.joined(separator: " "))\n".utf8))
        }
        do {
            let start = Date()
            let mesh = try await mesh(for: scan)
            let report = try await report(for: scan)
            var line = "REPORT frames \(scan.usedFrames) photos \(scan.photoCount ?? 0) missing \(mesh.missingAreas().map(\.rawValue)) problem \(report?.landmarkProblem ?? "none")"
            for kind in MeasurementKind.allCases {
                line += " | \(kind.rawValue) " + (report?.values[kind].map { String(format: "%.1f", kind.isAngle ? $0 : $0 * 1000) } ?? "-")
            }
            FileHandle.standardError.write(Data((line + " | seconds \(Date().timeIntervalSince(start))\n").utf8))
            // Several scans show how much the glasses sizes differ between scans of the same head.
            for scan in scans.prefix(6) where scan.hasHead == true {
                let fit = try await glassesFit(for: scan)
                FileHandle.standardError.write(Data("GLASSES \(scan.date.formatted(date: .omitted, time: .shortened)) temples \(fit?.templeWidth ?? .nan) eyes \(fit?.eyeCenters ?? .nan) nose \(fit?.noseAtBridge ?? .nan) ear \(fit?.ear ?? .nan)\n".utf8))
                if let form = fit?.form {
                    FileHandle.standardError.write(Data("GLASSES form length \(form.length) hairline \(form.foundHairline) forehead \(form.forehead) jaw \(form.jaw) chin \(form.chin) \(form.match)\n".utf8))
                }
                if let fit {
                    let front = GlassesShape.allCases.map { "\($0.rawValue) \(String(format: "%.1f", fit.distance(of: GlassesFrame(lens: 46, bridge: 18, arm: 140), shape: $0, rim: .thick) * 1000))" }
                    FileHandle.standardError.write(Data("GLASSES front mm before the nose bridge: \(front.joined(separator: ", "))\n".utf8))
                }
            }
            for scan in scans where scan.hasHead == true {
                guard let fit = try await glassesFit(for: scan) else { continue }
                let head = try await head(for: scan).0
                let times = await Task.detached { (0..<40).map { k -> Double in
                    let start = Date(), shape = GlassesShape.allCases[k % GlassesShape.allCases.count], rim = GlassesRim.allCases[k / 10], lens = GlassesLens.allCases[k % 4]
                    let model = fit.model(for: GlassesFrame(lens: 50, bridge: 18, arm: 145), shape: shape, rim: rim, color: .tortoise)
                    _ = GlassesNode.look(model, color: .tortoise, lens: lens, light: fit.light(on: head, under: model, lens: lens), chin: fit.chin)
                    return Date().timeIntervalSince(start)
                } }.value
                FileHandle.standardError.write(Data("GLASSES drawn 40 times, longest \(times.max() ?? 0) s, memory \(os_proc_available_memory() / 1_048_576) MB free\n".utf8))
            }
            for scan in scans where scan.hasHead == true {
                let start = Date()
                guard let studio = try await hairStudio(for: scan) else {
                    FileHandle.standardError.write(Data("HAIR \(scan.date.formatted(date: .omitted, time: .shortened)) no head shape\n".utf8))
                    continue
                }
                let ready = Date(), color = studio.base.hairColor ?? .one
                let looks = await Task.detached { [HairStyle.crew, .afro, .waves].map { style -> (HairLook, Double) in
                    let start = Date()
                    let look = HairNode.look(studio.base, on: studio.head, HairChoice(style: style, length: style.usualLength, beard: .full, beardLength: 0.028), color: color, keepsHairline: true)
                    return (look, Date().timeIntervalSince(start))
                } }.value
                if scan.id == scans.first?.id {
                    for (style, look) in zip(["nothing", "crew cut", "afro", "long waves"], [nil] + looks.map { Optional($0.0) }) {
                        FileHandle.standardError.write(Data("HAIR \(style): \(await PictureCounter.rate(of: look)) pictures in a second\n".utf8))
                    }
                }
                FileHandle.standardError.write(Data("HAIR \(scan.date.formatted(date: .omitted, time: .shortened)) \(studio.base.summary) open \(ready.timeIntervalSince(start)) s, styles \(looks.map(\.1)) s, memory \(os_proc_available_memory() / 1_048_576) MB free\n".utf8))
            }
        } catch {
            FileHandle.standardError.write(Data("REPORT failed: \(error.localizedDescription)\n".utf8))
        }
    }

    #if targetEnvironment(simulator)
    /// The simulator has no depth camera, so `-demo` adds artificial heads to test the other screens.
    func addDemoScanIfRequested() async {
        guard CommandLine.arguments.contains("-demo"), scans.isEmpty else { return }
        do {
            for (seed, bump) in [(1, 0), (2, 0.003), (3, 0.003)] as [(UInt64, Float)] {
                let scan = try await Task.detached {
                    let head = SyntheticHead(leftCheekBump: bump)
                    let built = try Reconstructor().reconstruct(head.frames(noise: 0.0008, poseShift: 0.003, poseAngle: 0.026, seed: seed))
                    let texture = TextureBuilder().build(mesh: built.mesh, photos: head.photos(poseShift: 0.002, poseAngle: 0.012, seed: seed).photos)
                    return BuiltScan(built, texture, isStraight: true)
                }.value
                try await save(scan)
            }
            // The artificial head has no clear nose and lips. This one has, so the report can be tested. Eye, nose and mouth sizes are made up.
            for shift in [Float(0), 2.4] {
                let mesh = KnownFace.mesh(chinShift: shift)
                let info = try await save(BuiltScan(Reconstruction(mesh: mesh), nil, isStraight: true))
                guard let measured = mesh.report() else { continue }
                var values = measured.values
                for (kind, value) in [(.eyeDistance, 0.0321), (.outerEyeDistance, 0.0884), (.leftEyeWidth, 0.0287), (.rightEyeWidth, 0.0281), (.leftEyeTilt, 4.1),
                                      (.rightEyeTilt, 3.2), (.noseWidth, 0.0352), (.mouthWidth, 0.0601)] as [(MeasurementKind, Float)] { values[kind] = value }
                try JSONEncoder().encode(FaceReport(outline: measured.outline, values: values)).write(to: reportURL(info.id))
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    #endif
}

/// The picture files of one scan.
private struct PictureFolder: Sendable {
    let url: URL
    /// The files exchange left and right. Everything that is read here is corrected.
    let isMirrored: Bool
    var color: URL { url.appending(path: "color.jpg") }
    var cameras: URL { url.appending(path: "cameras.json") }
    func map(_ map: SkinMap) -> URL { url.appending(path: "map-\(map.rawValue).jpg") }
    func photo(_ index: Int) -> URL { url.appending(path: "photo-\(index).jpg") }

    var headMesh: URL { url.appending(path: "head.mesh") }
    var headColor: URL { url.appending(path: "head-color.jpg") }
    private var places: URL { url.appending(path: "layout.bin") }
    private var headPlaces: URL { url.appending(path: "head-layout.bin") }

    func readCameras() throws -> [PhotoCamera] {
        let stored = try JSONDecoder().decode([PhotoCamera].self, from: Data(contentsOf: cameras))
        return isMirrored ? stored.map { $0.mirrored() } : stored
    }

    func readPhoto(_ index: Int) throws -> CGImage {
        let image = try TexturePainter.read(photo(index))
        guard isMirrored else { return image }
        guard let turned = image.mirrored() else { throw ImageError.unreadable }
        return turned
    }

    func readHead() throws -> FaceMesh {
        guard let head = FaceMesh(encoded: try Data(contentsOf: headMesh)) else { throw ScanStoreError.damaged }
        return isMirrored ? head.mirrored() : head
    }

    func layout(size: Int) throws -> TextureLayout { try read(places, size) }
    func headLayout(size: Int) throws -> TextureLayout { try read(headPlaces, size) }

    func write(_ head: FaceMesh, _ texture: FaceTexture) throws {
        let size = texture.layout.size
        try head.encoded().write(to: headMesh, options: [.atomic, .completeFileProtection])
        try texture.layout.encoded().write(to: headPlaces, options: [.atomic, .completeFileProtection])
        try TexturePainter.write(rgb: texture.color, width: size, height: size, to: headColor)
    }

    private func read(_ url: URL, _ size: Int) throws -> TextureLayout {
        guard let layout = TextureLayout(encoded: try Data(contentsOf: url), size: size) else { throw ScanStoreError.damaged }
        return isMirrored ? layout.mirrored() : layout
    }

    func write(_ texture: FaceTexture, _ photos: [FacePhoto]) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let size = texture.layout.size
        try texture.layout.encoded().write(to: places, options: [.atomic, .completeFileProtection])
        try TexturePainter.write(rgb: texture.color, width: size, height: size, to: color)
        for map in SkinMap.allCases { try TexturePainter.write(channel: map.rawValue, of: texture.skin, size: size, to: self.map(map)) }
        for (i, p) in photos.enumerated() { try TexturePainter.write(rgb: p.pixels, width: p.width, height: p.height, to: photo(i)) }
        try JSONEncoder().encode(photos.map(PhotoCamera.init)).write(to: cameras, options: [.atomic, .completeFileProtection])
    }
}

/// For the diagnostic start: how smoothly drawn hair turns on this iPhone.
private final class PictureCounter: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) { lock.withLock { count += 1 } }

    @MainActor static func rate(of look: HairLook?) async -> Int {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return 0 }
        let view = SCNView(frame: CGRect(x: 0, y: 100, width: window.bounds.width, height: window.bounds.height * 0.48)), scene = SCNScene(), camera = SCNNode(), turning = SCNNode(), counter = PictureCounter()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        camera.camera?.zNear = 0.01
        camera.simdPosition = [0, 0, 0.62]
        turning.runAction(.repeatForever(.rotateBy(x: 0, y: 6.28, z: 0, duration: 3)), completionHandler: nil)
        turning.addChildNode(camera)
        scene.rootNode.addChildNode(turning)
        if let look { scene.rootNode.addChildNode(look.node) }
        view.scene = scene
        view.pointOfView = camera
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 120
        view.rendersContinuously = true
        view.delegate = counter
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        // The measurement needs a fixed time, after the first pictures.
        try? await Task.sleep(for: .seconds(1))
        let before = counter.lock.withLock { counter.count }
        try? await Task.sleep(for: .seconds(2))
        return (counter.lock.withLock { counter.count } - before) / 2
    }
}
