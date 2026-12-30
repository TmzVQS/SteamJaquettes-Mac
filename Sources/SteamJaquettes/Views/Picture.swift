import SwiftUI

/// Une image du disque ou de SteamGridDB, chargée en arrière-plan et réduite.
struct Picture: View {
    let url: URL?
    let date: Date?
    let side: Int
    let fills: Bool
    let placeholder: String
    @State private var image: NSImage?
    @State private var failed = false

    init(url: URL?, side: Int = 480, fills: Bool = true, placeholder: String = "") {
        self.init(url, nil, side, fills, placeholder)
    }

    init(_ art: Library.Art?, side: Int, fills: Bool = true, placeholder: String = "") {
        self.init(art?.url, art?.date, side, fills, placeholder)
    }

    private init(_ url: URL?, _ date: Date?, _ side: Int, _ fills: Bool, _ placeholder: String) {
        self.url = url; self.date = date; self.side = side; self.fills = fills; self.placeholder = placeholder
        // Déjà en mémoire : affichée tout de suite, sans case grise.
        _image = State(initialValue: Pictures.cached(Self.key(url, date, side)))
    }

    /// Avec la date : une image remplacée sous le même nom est relue.
    private static func key(_ url: URL?, _ date: Date?, _ side: Int) -> String {
        url.map { "\(side) \(date?.timeIntervalSince1970 ?? 0) \($0.absoluteString)" } ?? ""
    }

    var body: some View {
        let key = Self.key(url, date, side)
        ZStack {
            if let image, url != nil {
                if fills {
                    Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                } else {
                    Image(nsImage: image).resizable().scaledToFit()
                }
            } else {
                Rectangle().fill(.quaternary.opacity(0.5))
                if url == nil { Text(placeholder).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(4) }
                else if failed { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
            }
        }
        .task(id: key) {
            failed = false
            guard let url else { image = nil; return }
            let loaded = await Pictures.load(url, max: side, key: key)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}
