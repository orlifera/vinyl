import AppKit
import ImageIO
import VinylCore

/// Where a scene's files come from. The user's folder wins over the app bundle, file
/// by file, so photo plates and calibrated geometry can be dropped in without rebuilding:
///   ~/Library/Application Support/Vinyl/Scenes/<scene>/
///     background.png        full room (required to switch from placeholder art)
///     foreground.png        transparent; things on top of the record/sleeve (tonearm, stand lip)
///     lighting_overlay.png  transparent; multiplied over everything (shadows, light colour)
///     turntable_only.png    transparent cut-out of the turntable for Hide background
///     scene.json            live-layer geometry (written by Edit scene geometry…)
enum SceneAssets {
    static let changed = Notification.Name("VinylSceneFilesChanged")

    static var userRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vinyl/Scenes", isDirectory: true)
    }

    static func userDir(_ id: SceneID) -> URL {
        userRoot.appendingPathComponent(id.rawValue, isDirectory: true)
    }

    /// Creates the user's scene folders (empty) so there's somewhere obvious to drop files.
    static func ensureUserDirs() {
        for id in SceneID.allCases {
            try? FileManager.default.createDirectory(at: userDir(id), withIntermediateDirectories: true)
        }
    }

    static func url(_ id: SceneID, _ file: String) -> URL? {
        let user = userDir(id).appendingPathComponent(file)
        if FileManager.default.fileExists(atPath: user.path) { return user }
        let name = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
        return Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Scenes/\(id.rawValue)")
    }

    /// Loads a plate image, downsampled to what the largest screen can show
    /// (5K plates on a smaller display would just waste memory).
    static func image(_ id: SceneID, _ file: String) -> CGImage? {
        guard let url = url(id, file),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let maxScreen = NSScreen.screens.map { $0.frame.width * $0.backingScaleFactor }.max() ?? 2560
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(2560, maxScreen * 1.1),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        if img == nil { NSLog("Vinyl: couldn't read \(url.path)") }
        return img
    }

    /// Writes calibrated geometry to the user's folder.
    static func save(_ config: SceneConfig, for id: SceneID) throws {
        ensureUserDirs()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(config.rounded()).write(to: userDir(id).appendingPathComponent("scene.json"), options: .atomic)
    }

    /// Removes the user's scene.json so the bundled geometry applies again.
    static func resetGeometry(for id: SceneID) {
        try? FileManager.default.removeItem(at: userDir(id).appendingPathComponent("scene.json"))
    }

    static func hasUserGeometry(_ id: SceneID) -> Bool {
        FileManager.default.fileExists(atPath: userDir(id).appendingPathComponent("scene.json").path)
    }
}

extension SceneConfig {
    static func load(_ id: SceneID) -> SceneConfig {
        if let url = SceneAssets.url(id, "scene.json"), let data = try? Data(contentsOf: url) {
            do { return try JSONDecoder().decode(SceneConfig.self, from: data) }
            catch { NSLog("Vinyl: bad scene.json at \(url.path): \(error)") }
        }
        return builtin(id)
    }
}

extension SceneFeatures {
    /// The user supplied photo plates for this scene.
    static func hasPhotoPlates(_ id: SceneID) -> Bool {
        SceneAssets.url(id, "background.png") != nil
    }
}
