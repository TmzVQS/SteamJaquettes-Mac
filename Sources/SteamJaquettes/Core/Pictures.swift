import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Pictures {
    /// L'image telle que Steam sait la lire : PNG et JPEG gardés tels quels,
    /// tout le reste (WebP, ICO, HEIC…) converti en PNG.
    static func steamReady(_ data: Data, pngOnly: Bool) -> (data: Data, ext: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String? else { return nil }
        if type == UTType.png.identifier { return (data, "png") }
        if type == UTType.jpeg.identifier, !pngOnly { return (data, "jpg") }
        // Un .ico contient plusieurs tailles : la plus grande.
        let images = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
        guard let image = images.max(by: { $0.width < $1.width }), let png = png(image) else { return nil }
        return (png, "png")
    }

    static func png(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// L'icône que le Finder montre pour ce fichier, en 256×256.
    static func fileIcon(_ path: String) -> Data? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var rect = NSRect(x: 0, y: 0, width: 256, height: 256)
        return NSWorkspace.shared.icon(forFile: path).cgImage(forProposedRect: &rect, context: nil, hints: nil).flatMap(png)
    }

    static func thumbnail(_ source: CGImageSource, max side: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { NSImage(cgImage: $0, size: .zero) }
    }

    // MARK: - Chargement

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 600
        return c
    }()

    static func date(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    static func cached(_ key: String) -> NSImage? { cache.object(forKey: key as NSString) }

    static func load(_ url: URL, max side: Int, key: String) async -> NSImage? {
        if let hit = cached(key) { return hit }
        let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            let data = url.isFileURL ? try? Data(contentsOf: url) : try? await SteamGridDB.download(url)
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return thumbnail(source, max: side)
        }.value
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }
}
