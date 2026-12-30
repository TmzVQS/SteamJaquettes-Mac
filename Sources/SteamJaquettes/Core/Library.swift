import AppKit
import Observation

/// Les réglages, dans `~/Library/Application Support/SteamJaquettes/config.json`.
struct Config: Codable {
    struct Match: Codable, Hashable { var id: Int; var name: String }
    var apiKey = ""
    var account = ""
    /// Le jeu SteamGridDB choisi pour chaque raccourci (« compte:appid »).
    var matches: [String: Match] = [:]
    /// Les modifications qui attendent la fermeture de Steam, par compte.
    var pending: [String: [ShortcutChange]] = [:]
    var gameFolders: [String] = []

    private static let file: URL = {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["JAQUETTES_CONFIG"] { return URL(fileURLWithPath: test) }
        #endif
        return URL.applicationSupportDirectory.appendingPathComponent("SteamJaquettes/config.json")
    }()

    static func load() -> Config {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Config.self, from: $0) } ?? Config()
    }

    func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: Self.file, options: .atomic)
        // La clé est personnelle : lisible par ce compte Mac seulement.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }
}

@MainActor @Observable
final class Library {
    struct Notice: Equatable { var text: String; var isError: Bool }
    struct Progress { var done: Int; var total: Int; var name: String }
    /// Une image en place. La date compte : une image remplacée garde souvent le même nom.
    struct Art: Hashable { let url: URL; let date: Date? }
    struct Job: Hashable { let appid: UInt32; let kind: ArtKind }

    private(set) var config = Config.load()
    private(set) var accounts: [SteamAccount] = []
    private(set) var games: [Shortcut] = []
    private(set) var art: [UInt32: [ArtKind: Art]] = [:]
    private(set) var loadError: String?
    private(set) var steamRunning = SteamProcess.isRunning
    /// Des images ont changé pendant que Steam était ouvert.
    private(set) var needsRestart = false
    private(set) var restarting = false
    private(set) var filling: Progress?
    private(set) var saving: Set<Job> = []
    var notice: Notice?
    var selection: UInt32?

    @ObservationIgnored private var fillTask: Task<Void, Never>?
    @ObservationIgnored private var stamp: Date?

    init() {
        accounts = Steam.accounts()
        reload()
        writePending()
        selection = games.first?.id
        Task { [weak self] in
            while let self {
                self.poll()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: - Compte et jeux

    var account: SteamAccount? { accounts.first { $0.id == config.account } ?? accounts.first }
    var selected: Shortcut? { games.first { $0.id == selection } }
    var hasKey: Bool { !config.apiKey.isEmpty }
    var pending: [ShortcutChange] { account.flatMap { config.pending[$0.id] } ?? [] }

    func use(account id: String) {
        guard filling == nil, !restarting else { return }
        config.account = id
        save()
        reload()
        writePending()
        selection = games.first?.id
    }

    private func save() {
        do { try config.save() }
        catch { notice = .init(text: "Réglages non enregistrés : \(error.localizedDescription)", isError: true) }
    }

    private var fileDate: Date? {
        account.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.shortcuts.path)[.modificationDate] as? Date }
    }

    func reload() {
        stamp = fileDate
        guard let account else { games = []; return }
        do { games = try Steam.games(account, changes: pending); loadError = nil }
        catch { games = []; loadError = error.localizedDescription }
        refreshArt()
        if selected == nil { selection = games.first?.id }
    }

    private func refreshArt() {
        guard let account else { art = [:]; return }
        art = Dictionary(games.map { game in
            (game.id, Dictionary(uniqueKeysWithValues: ArtKind.allCases.compactMap { k in Steam.artFile(account, game, k).map { (k, Art(url: $0, date: Pictures.date($0))) } }))
        }, uniquingKeysWith: { a, _ in a })
    }

    func missing(_ id: UInt32) -> [ArtKind] { ArtKind.allCases.filter { art[id]?[$0] == nil } }

    private func poll() {
        guard !restarting else { return }
        let running = SteamProcess.isRunning
        if running != steamRunning { steamRunning = running }
        if accounts.isEmpty {
            accounts = Steam.accounts()
            if !accounts.isEmpty { reload() }
        }
        if !running {
            // Steam relira tout à son prochain démarrage.
            if needsRestart { needsRestart = false }
            if !pending.isEmpty, loadError == nil { writePending() }
        }
        if fileDate != stamp { reload() }
    }

    // MARK: - Modifications de la liste

    @ObservationIgnored private var lastWriteError: String?

    private func change(_ changes: [ShortcutChange]) {
        guard let account else { return }
        config.pending[account.id, default: []] += changes
        save()
        steamRunning = SteamProcess.isRunning
        writePending()
        reload()
    }

    /// Écrit ce qui attend, si Steam est fermé.
    private func writePending() {
        guard let account, !pending.isEmpty, !SteamProcess.isRunning else { return }
        do {
            try Steam.write(pending, to: account)
            config.pending[account.id] = nil
            lastWriteError = nil
            save()
            reload()
        } catch {
            // poll() réessaie toutes les 2 secondes : ne le dire qu'une fois.
            if lastWriteError != error.localizedDescription {
                lastWriteError = error.localizedDescription
                notice = .init(text: error.localizedDescription, isError: true)
            }
        }
    }

    func suggestions() async -> [Candidate] {
        let known = Set(games.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        let folders = Set(config.gameFolders + games.filter { $0.path.hasSuffix(".app") }.map { ($0.path as NSString).deletingLastPathComponent })
        return await Task.detached {
            GameFinder.suggestions(folders: folders.sorted().map { URL(fileURLWithPath: $0) }, alreadyInSteam: known)
        }.value
    }

    func remember(folders: [URL]) {
        for f in folders.map(\.standardizedFileURL.path) where !config.gameFolders.contains(f) { config.gameFolders.append(f) }
        save()
    }

    func add(_ candidates: [Candidate], fill: Bool) {
        var taken = Set(games.map(\.appid))
        var changes: [ShortcutChange] = []
        for c in candidates {
            let trimmed = c.name.trimmingCharacters(in: .whitespaces)
            let name = trimmed.isEmpty ? Candidate(URL(fileURLWithPath: c.path)).name : trimmed
            let id = Steam.newAppID(path: c.path, name: name, taken: taken)
            taken.insert(id)
            changes.append(.add(appid: id, name: name, path: c.path))
        }
        guard !changes.isEmpty else { return }
        change(changes)
        selection = changes.first?.appid
        if fill, hasKey { self.fill(only: Set(changes.map(\.appid))) }
        else {
            // Sans clé SteamGridDB, le jeu a au moins son icône.
            for c in changes { useOwnIcon(c.appid) }
        }
    }

    func rename(_ id: UInt32, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != games.first(where: { $0.id == id })?.name else { return }
        change([.rename(appid: id, name: name)])
    }

    /// Retire le jeu de Steam, avec ses images. Le jeu lui-même n'est pas touché.
    func remove(_ id: UInt32) {
        guard let account else { return }
        for kind in ArtKind.allCases { Steam.removeArt(account, id, kind) }
        config.matches["\(account.id):\(id)"] = nil
        change([.remove(appid: id)])
    }

    func launch(_ game: Shortcut) { NSWorkspace.shared.open(game.launchURL) }

    func isWaiting(_ id: UInt32) -> Bool {
        pending.contains { if case .add(let a, _, _) = $0 { a == id } else { false } }
    }

    // MARK: - Images

    private func didSave(_ url: URL, _ id: UInt32, _ kind: ArtKind) {
        if kind == .icon { change([.icon(appid: id, path: url.path)]) }
        if SteamProcess.isRunning { needsRestart = true }
        refreshArt()
    }

    private func store(_ data: Data, account: SteamAccount, id: UInt32, kind: ArtKind) throws {
        didSave(try Steam.saveArt(account, id, kind, data), id, kind)
    }

    func apply(_ picture: SteamGridDB.Picture, to id: UInt32, _ kind: ArtKind) {
        guard let account, saving.insert(Job(appid: id, kind: kind)).inserted else { return }
        Task {
            defer { saving.remove(Job(appid: id, kind: kind)) }
            do { try store(try await SteamGridDB.download(picture.url), account: account, id: id, kind: kind) }
            catch { notice = .init(text: error.localizedDescription, isError: true) }
        }
    }

    /// Une image choisie sur le Mac.
    func apply(file: URL, to id: UInt32, _ kind: ArtKind) {
        guard let account else { return }
        do { try store(try Data(contentsOf: file), account: account, id: id, kind: kind) }
        catch { notice = .init(text: error.localizedDescription, isError: true) }
    }

    /// L'icône du jeu lui-même, telle que le Finder la montre.
    @discardableResult
    func useOwnIcon(_ id: UInt32) -> Bool {
        guard let account, let game = games.first(where: { $0.id == id }), let data = Pictures.fileIcon(game.path) else { return false }
        do { try store(data, account: account, id: id, kind: .icon); return true }
        catch { notice = .init(text: error.localizedDescription, isError: true); return false }
    }

    func removeArt(_ id: UInt32, _ kind: ArtKind) {
        guard let account else { return }
        Steam.removeArt(account, id, kind)
        if kind == .icon { change([.icon(appid: id, path: "")]) }
        if SteamProcess.isRunning { needsRestart = true }
        refreshArt()
    }

    // MARK: - SteamGridDB

    func setKey(_ key: String) {
        config.apiKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func match(_ id: UInt32) -> Config.Match? { account.flatMap { config.matches["\($0.id):\(id)"] } }

    func setMatch(_ id: UInt32, _ game: SteamGridDB.Game) {
        guard let account else { return }
        config.matches["\(account.id):\(id)"] = .init(id: game.id, name: game.name)
        save()
    }

    /// Prend l'image la mieux notée pour chaque image manquante, sans jamais
    /// remplacer une image déjà en place.
    func fill(only: Set<UInt32>? = nil) {
        guard let account, filling == nil else { return }
        let targets = games.filter { (only?.contains($0.id) ?? true) && !missing($0.id).isEmpty }
        guard !targets.isEmpty else {
            notice = .init(text: "Il ne manque aucune image.", isError: false)
            return
        }
        filling = Progress(done: 0, total: targets.count, name: targets[0].name)
        fillTask = Task {
            var added = 0, problems: [String] = []
            games: for (i, game) in targets.enumerated() {
                if Task.isCancelled { break }
                filling = Progress(done: i, total: targets.count, name: game.name)
                do {
                    var id = match(game.id)?.id
                    if id == nil {
                        let term = SteamGridDB.searchTerm(game.name)
                        if let found = SteamGridDB.best(try await SteamGridDB.search(term, key: config.apiKey), for: term) {
                            setMatch(game.id, found)
                            id = found.id
                        } else { problems.append("\(game.name) : introuvable sur SteamGridDB, essaie un autre nom") }
                    }
                    if let id {
                        for kind in missing(game.id) {
                            if Task.isCancelled { break games }
                            guard let best = try await SteamGridDB.pictures(game: id, kind: kind, key: config.apiKey).first else { continue }
                            try store(try await SteamGridDB.download(best.url), account: account, id: game.id, kind: kind)
                            added += 1
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                    problems.append("\(game.name) : \(error.localizedDescription)")
                    if error as? SteamGridDB.Failure == .badKey { break }
                }
                // À défaut, l'icône du jeu lui-même.
                if missing(game.id).contains(.icon), useOwnIcon(game.id) { added += 1 }
            }
            let stopped = Task.isCancelled
            filling = nil
            let count = switch added { case 0: "Aucune image ajoutée."; case 1: "1 image ajoutée."; default: "\(added) images ajoutées." }
            notice = .init(text: ([(stopped ? "Arrêté. " : "") + count] + problems).joined(separator: "\n"), isError: !problems.isEmpty)
        }
    }

    func stopFilling() { fillTask?.cancel() }

    // MARK: - Redémarrer Steam

    func restartSteam() {
        guard !restarting, let account else { return }
        restarting = true
        Task {
            defer { restarting = false; steamRunning = SteamProcess.isRunning; reload() }
            do {
                try await SteamProcess.quit()
                // Même si l'écriture échoue, Steam est rouvert.
                let result = Result { try Steam.write(pending, to: account) }
                if case .success = result { config.pending[account.id] = nil; save() }
                needsRestart = false
                try await SteamProcess.open()
                try result.get()
                notice = .init(text: "Steam redémarre avec tes changements.", isError: false)
            } catch { notice = .init(text: error.localizedDescription, isError: true) }
        }
    }
}
