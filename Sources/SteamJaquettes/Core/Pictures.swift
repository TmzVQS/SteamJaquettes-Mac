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
        // Redessinée dans le bon sens : une photo peut être enregistrée tournée.
        guard let image = render(source, max: 4096), let png = png(image) else { return nil }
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

    /// L'image à l'endroit, réduite si besoin. Un .ico contient plusieurs
    /// tailles : la plus grande est prise.
    static func render(_ source: CGImageSource, max side: Int) -> CGImage? {
        func width(_ i: Int) -> Int {
            (CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0
        }
        let count = CGImageSourceGetCount(source)
        let index = CGImageSourceGetType(source) as String? == UTType.ico.identifier ? (0..<count).max { width($0) < width($1) } ?? 0 : 0
        return CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    // MARK: - Chargement

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        // En octets : un grand arrière-plan pèse cent fois une vignette.
        c.totalCostLimit = 40 << 20
        return c
    }()

    static func date(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    static func cached(_ key: String) -> NSImage? { cache.object(forKey: key as NSString) }

    /// Hors du fil principal, et abandonné si la vue disparaît.
    nonisolated static func load(_ url: URL, max side: Int, key: String) async -> NSImage? {
        if let hit = cached(key) { return hit }
        let data = url.isFileURL ? try? Data(contentsOf: url) : try? await SteamGridDB.download(url)
        guard !Task.isCancelled, let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = render(source, max: side) else { return nil }
        let image = NSImage(cgImage: picture, size: .zero)
        cache.setObject(image, forKey: key as NSString, cost: picture.bytesPerRow * picture.height)
        return image
    }
}
