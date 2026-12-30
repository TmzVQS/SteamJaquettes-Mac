import Foundation

/// Les cinq images qu'un jeu peut avoir dans la bibliothèque Steam.
enum ArtKind: String, CaseIterable, Identifiable, Codable {
    case cover, wide, hero, logo, icon
    var id: String { rawValue }

    var label: String {
        switch self {
        case .cover: "Couverture"
        case .wide: "Grande couverture"
        case .hero: "Arrière-plan"
        case .logo: "Logo"
        case .icon: "Icône"
        }
    }

    var help: String {
        switch self {
        case .cover: "L'image verticale de la bibliothèque (600×900)."
        case .wide: "L'image horizontale montrée dans « Jeux récents » (920×430)."
        case .hero: "La grande image en haut de la page du jeu (1920×620)."
        case .logo: "Le titre du jeu, posé sur l'arrière-plan."
        case .icon: "La petite image de la liste des jeux, à gauche dans Steam."
        }
    }

    /// Fin du nom de fichier dans `grid/`, avant l'extension.
    var suffix: String {
        switch self {
        case .cover: "p"
        case .wide: ""
        case .hero: "_hero"
        case .logo: "_logo"
        case .icon: "_icon"
        }
    }
}

struct SteamAccount: Identifiable, Hashable {
    let id: String
    let name: String
    let folder: URL
    var config: URL { folder.appendingPathComponent("config") }
    var shortcuts: URL { config.appendingPathComponent("shortcuts.vdf") }
    var grid: URL { config.appendingPathComponent("grid") }
}

/// Un jeu ajouté à Steam à la main (« jeu non-Steam »).
struct Shortcut: Identifiable, Hashable {
    /// L'identifiant du raccourci, celui des fichiers de `grid/`.
    let appid: UInt32
    var name: String
    var exe: String
    var icon: String
    var id: UInt32 { appid }

    /// Steam écrit le chemin entre guillemets, comme sur une ligne de commande.
    /// Des options peuvent suivre le guillemet fermant.
    var path: String {
        let text = exe.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("\"") else { return text }
        return String(text.dropFirst().prefix { $0 != "\"" })
    }
    var fileExists: Bool { FileManager.default.fileExists(atPath: path) }
    var launchURL: URL { URL(string: "steam://rungameid/\(UInt64(appid) << 32 | 0x0200_0000)")! }
}

/// Une modification de `shortcuts.vdf`. Steam réécrit ce fichier à sa façon
/// tant qu'il est ouvert : les modifications attendent donc sa fermeture, et
/// sont alors appliquées au fichier tel que Steam l'a laissé.
enum ShortcutChange: Codable, Equatable {
    case add(appid: UInt32, name: String, path: String)
    case icon(appid: UInt32, path: String)
    case rename(appid: UInt32, name: String)
    case remove(appid: UInt32)

    var appid: UInt32 {
        switch self {
        case .add(let id, _, _), .icon(let id, _), .rename(let id, _), .remove(let id): id
        }
    }
}

enum Steam {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static var root: URL {
        #if DEBUG
        // Essais sur une copie, jamais sur le vrai Steam.
        if let test = ProcessInfo.processInfo.environment["JAQUETTES_STEAM"] { return URL(fileURLWithPath: test) }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Steam")
    }

    // MARK: - Comptes

    /// Les comptes connectés un jour sur ce Mac, le dernier utilisé d'abord.
    static func accounts(root: URL = root) -> [SteamAccount] {
        let fm = FileManager.default
        let names = personaNames(root: root)
        let folders = (try? fm.contentsOfDirectory(at: root.appendingPathComponent("userdata"), includingPropertiesForKeys: nil)) ?? []
        func lastUse(_ a: SteamAccount) -> Date {
            let file = a.config.appendingPathComponent("localconfig.vdf")
            return (try? fm.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? .distantPast
        }
        return folders.compactMap { folder -> SteamAccount? in
            guard let n = UInt64(folder.lastPathComponent), n != 0 else { return nil }
            return SteamAccount(id: String(n), name: names[n] ?? "Compte \(n)", folder: folder)
        }
        .sorted { lastUse($0) > lastUse($1) }
    }

    /// Lit `config/loginusers.vdf` (texte) : numéro de compte → pseudo.
    static func personaNames(root: URL) -> [UInt64: String] {
        guard let text = try? String(contentsOf: root.appendingPathComponent("config/loginusers.vdf"), encoding: .utf8) else { return [:] }
        var out: [UInt64: String] = [:]
        var current: UInt64?
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = quoted(line)
            if fields.count == 1, let id = UInt64(fields[0]), id > 76_561_197_960_265_728 {
                current = id - 76_561_197_960_265_728
            } else if fields.count == 2, fields[0].lowercased() == "personaname", let current {
                out[current] = fields[1]
            }
        }
        return out
    }

    /// Les textes entre guillemets d'une ligne.
    private static func quoted(_ line: Substring) -> [String] {
        var out: [String] = [], current: String?, escaped = false
        for c in line {
            if escaped { current?.append(c); escaped = false }
            else if c == "\\", current != nil { escaped = true }
            else if c == "\"" { if let s = current { out.append(s); current = nil } else { current = "" } }
            else { current?.append(c) }
        }
        return out
    }

    // MARK: - Jeux

    private static func shortcut(_ entry: VDF) -> Shortcut? {
        guard let name = entry["AppName"]?.string else { return nil }
        let exe = entry["Exe"]?.bytes ?? []
        // Les raccourcis très anciens n'ont pas d'« appid » : Steam le calcule.
        let id: UInt32 = if let i = entry["appid"]?.int, i != 0 { UInt32(bitPattern: i) }
                         else { VDF.crc32(exe + (entry["AppName"]?.bytes ?? [])) | 0x8000_0000 }
        return Shortcut(appid: id, name: name, exe: String(decoding: exe, as: UTF8.self), icon: entry["icon"]?.string ?? "")
    }

    /// La racine de `shortcuts.vdf`, vide si Steam ne l'a pas encore créé.
    private static func load(_ account: SteamAccount) throws -> (root: VDF, closed: Bool, data: Data?) {
        guard FileManager.default.fileExists(atPath: account.shortcuts.path) else {
            return (.map([.init("shortcuts", .map([]))]), true, nil)
        }
        let data: Data
        do { data = try Data(contentsOf: account.shortcuts) }
        catch { throw Failure("Impossible de lire la liste des jeux de Steam : \(error.localizedDescription)") }
        if data.isEmpty { return (.map([.init("shortcuts", .map([]))]), true, data) }
        do {
            let (root, closed) = try VDF.parse(data)
            return (root, closed, data)
        } catch { throw Failure("La liste des jeux de Steam est illisible (\(error.localizedDescription)).") }
    }

    /// Les jeux du compte, tels qu'ils seront une fois `changes` appliquées.
    static func games(_ account: SteamAccount, changes: [ShortcutChange] = []) throws -> [Shortcut] {
        var root = try load(account).root
        apply(changes, to: &root)
        var seen = Set<UInt32>()
        return (root["shortcuts"]?.entries ?? []).compactMap { shortcut($0.value) }
            .filter { seen.insert($0.appid).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func apply(_ changes: [ShortcutChange], to root: inout VDF) {
        var list = root["shortcuts"]?.entries ?? []
        func index(_ id: UInt32) -> Int? { list.firstIndex { shortcut($0.value)?.appid == id } }
        for change in changes {
            switch change {
            case .add(let id, let name, let path):
                if index(id) == nil { list.append(.init(String(list.count), newEntry(id, name: name, path: path))) }
            case .icon(let id, let path):
                if let i = index(id) { list[i].value["icon"] = .text(path) }
            case .rename(let id, let name):
                if let i = index(id) { list[i].value["AppName"] = .text(name) }
            case .remove(let id):
                if let i = index(id) {
                    list.remove(at: i)
                    // Steam numérote les jeux sans trou.
                    for j in list.indices { list[j].key = Array(String(j).utf8) }
                }
            }
        }
        root["shortcuts"] = .map(list)
    }

    /// Un raccourci avec les mêmes champs, dans le même ordre, que ceux créés
    /// par « Ajouter un jeu non-Steam » dans Steam pour Mac.
    private static func newEntry(_ id: UInt32, name: String, path: String) -> VDF {
        var folder = (path as NSString).deletingLastPathComponent
        if !folder.hasSuffix("/") { folder += "/" }
        return .map([
            .init("appid", .int(Int32(bitPattern: id))),
            .init("AppName", .text(name)),
            .init("Exe", .text("\"\(path)\"")),
            .init("StartDir", .text(folder)),
            .init("icon", .text("")),
            .init("ShortcutPath", .text("")),
            .init("LaunchOptions", .text("")),
            .init("IsHidden", .int(0)),
            .init("AllowDesktopConfig", .int(1)),
            .init("AllowOverlay", .int(1)),
            .init("OpenVR", .int(0)),
            .init("Devkit", .int(0)),
            .init("DevkitGameID", .text("")),
            .init("DevkitOverrideAppID", .int(0)),
            .init("LastPlayTime", .int(0)),
            .init("FlatpakAppID", .text("")),
            .init("sortas", .text("")),
            .init("tags", .map([])),
        ])
    }

    /// Un identifiant libre pour un nouveau jeu (bit de poids fort à 1,
    /// comme tous les raccourcis de Steam).
    static func newAppID(path: String, name: String, taken: Set<UInt32>) -> UInt32 {
        var id = VDF.crc32(Array("\"\(path)\"\(name)".utf8)) | 0x8000_0000
        while taken.contains(id) { id = (id &+ 1) | 0x8000_0000 }
        return id
    }

    /// Écrit les modifications dans `shortcuts.vdf`. Steam doit être fermé.
    static func write(_ changes: [ShortcutChange], to account: SteamAccount) throws {
        guard !changes.isEmpty else { return }
        var (root, closed, original) = try load(account)
        if let original, !original.isEmpty {
            guard VDF.write(root, closed: closed) == original else {
                throw Failure("La liste des jeux de Steam a un format inattendu : elle n'a pas été modifiée.")
            }
        }
        apply(changes, to: &root)
        let data = VDF.write(root, closed: closed)
        do {
            try FileManager.default.createDirectory(at: account.config, withIntermediateDirectories: true)
            if let original {
                // La toute première version est gardée pour toujours, et la
                // dernière avant chaque modification aussi.
                let first = account.config.appendingPathComponent("shortcuts.vdf.jaquettes-sauvegarde")
                if !FileManager.default.fileExists(atPath: first.path) { try original.write(to: first) }
                try original.write(to: account.config.appendingPathComponent("shortcuts.vdf.jaquettes-precedent"), options: .atomic)
            }
            try data.write(to: account.shortcuts, options: .atomic)
        } catch { throw Failure("Impossible d'enregistrer la liste des jeux : \(error.localizedDescription)") }
    }

    // MARK: - Images

    private static let extensions = ["png", "jpg", "jpeg", "webp"]

    static func artFile(_ account: SteamAccount, _ game: Shortcut, _ kind: ArtKind) -> URL? {
        let fm = FileManager.default
        if kind == .icon {
            let url = URL(fileURLWithPath: game.icon)
            let image = ["png", "jpg", "jpeg", "ico", "webp", "bmp", "icns", "tga"].contains(url.pathExtension.lowercased())
            return image && fm.fileExists(atPath: url.path) ? url : nil
        }
        return extensions.lazy.map { target(account, game.appid, kind, $0) }.first { fm.fileExists(atPath: $0.path) }
    }

    private static func target(_ account: SteamAccount, _ id: UInt32, _ kind: ArtKind, _ ext: String) -> URL {
        account.grid.appendingPathComponent("\(id)\(kind.suffix).\(ext)")
    }

    /// Range une image là où Steam l'attend, à la place de la précédente.
    @discardableResult
    static func saveArt(_ account: SteamAccount, _ id: UInt32, _ kind: ArtKind, _ data: Data) throws -> URL {
        guard let (bytes, ext) = Pictures.steamReady(data, pngOnly: kind == .icon || kind == .logo) else {
            throw Failure("Ce fichier n'est pas une image lisible.")
        }
        let file = target(account, id, kind, ext)
        do {
            try FileManager.default.createDirectory(at: account.grid, withIntermediateDirectories: true)
            try bytes.write(to: file, options: .atomic)
        } catch { throw Failure("Impossible d'enregistrer l'image : \(error.localizedDescription)") }
        for other in extensions where other != ext { try? FileManager.default.removeItem(at: target(account, id, kind, other)) }
        return file
    }

    /// Retire une image (seulement dans `grid/`, jamais un fichier du jeu).
    static func removeArt(_ account: SteamAccount, _ id: UInt32, _ kind: ArtKind) {
        for ext in extensions { try? FileManager.default.removeItem(at: target(account, id, kind, ext)) }
    }
}
