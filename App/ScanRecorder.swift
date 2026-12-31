import FaceCore
import Foundation

/// With `-trace`, keeps the raw sensor images of the last scan, so that a problem can be repeated on the Mac.
/// The files stay on the iPhone and are removed at the next start.
enum ScanRecorder {
    private static let folder = URL.cachesDirectory.appending(path: "Recording", directoryHint: .isDirectory)

    static func removeOldRecording() {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do { try FileManager.default.removeItem(at: folder) } catch { report(error) }
    }

    static func record(_ frames: [DepthFrame], _ photos: [FacePhoto], _ sides: [DepthFrame], _ sidePhotos: [FacePhoto], _ lens: LensDistortion?, _ portrait: PortraitCamera.Portrait?) async {
        removeOldRecording()
        await Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let options: Data.WritingOptions = [.atomic, .completeFileProtection]
                for (i, frame) in frames.enumerated() { try frame.encoded().write(to: folder.appending(path: "frame-\(i).bin"), options: options) }
                for (i, frame) in sides.enumerated() { try frame.encoded().write(to: folder.appending(path: "side-\(i).bin"), options: options) }
                for (i, p) in (photos + sidePhotos).enumerated() {
                    try TexturePainter.write(rgb: p.pixels, width: p.width, height: p.height, to: folder.appending(path: "photo-\(i).jpg"))
                }
                if let portrait {
                    try portrait.depth.encoded().write(to: folder.appending(path: "portrait.bin"), options: options)
                    try TexturePainter.write(rgb: portrait.skin.pixels, width: portrait.skin.width, height: portrait.skin.height, to: folder.appending(path: "portrait-skin.jpg"))
                    try JSONEncoder().encode(PhotoCamera(portrait.skin)).write(to: folder.appending(path: "portrait.json"), options: options)
                }
                try JSONEncoder().encode(lens).write(to: folder.appending(path: "lens.json"), options: options)
                try JSONEncoder().encode((photos + sidePhotos).map(PhotoCamera.init)).write(to: folder.appending(path: "cameras.json"), options: options)
            } catch { report(error) }
        }.value
    }

    private static func report(_ error: Error) {
        FileHandle.standardError.write(Data("RECORDING failed: \(error.localizedDescription)\n".utf8))
    }
}
