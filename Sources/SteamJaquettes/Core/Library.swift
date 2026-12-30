import AppKit
import Observation

/// Les réglages, dans `~/Library/Application Support/SteamJaquettes/config.json`.
struct Config: Codable, Equatable {
    struct Match: Codable, Hashable { var id: Int; var name: String }
    var apiKey = ""
    var account = ""
    /// Le jeu SteamGridDB choisi pour chaque raccourci (« compte:appid »).
    var matches: [String: Match] = [:]
    /// Les modifications qui attendent la fermeture de Steam, par compte.
    var pending: [String: [ShortcutChange]] = [:]
    var gameFolders: [String] = []

    init() {}

    /// Un réglage absent ou illisible ne fait pas perdre les autres (la clé, surtout).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        apiKey = value(.apiKey, "")
        account = value(.account, "")
        matches = value(.matches, [:])
        pending = value(.pending, [:])
        gameFolders = value(.gameFolders, [])
    }

    /// Ajoute des modifications en attente, sans garder celles qu'elles rendent inutiles.
    mutating func queue(_ changes: [ShortcutChange], for account: String) {
        var list = pending[account] ?? []
        for change in changes {
            switch change {
            case .icon(let id, _): list.removeAll { if case .icon(id, _) = $0 { true } else { false } }
            case .rename(let id, _): list.removeAll { if case .rename(id, _) = $0 { true } else { false } }
            case .remove(let id):
                let neverWritten = list.contains { if case .add(id, _, _) = $0 { true } else { false } }
                list.removeAll { $0.appid == id }
                if neverWritten { continue }
            case .add: break
            }
            list.append(change)
        }
        pending[account] = list.isEmpty ? nil : list
    }

    static var file: URL {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["JAQUETTES_CONFIG"] { return URL(fileURLWithPath: test) }
        #endif
        return URL.applicationSupportDirectory.appendingPathComponent("SteamJaquettes/config.json")
    }

    static func load() -> Config {
        guard let data = try? Data(contentsOf: file) else { return Config() }
        if let config = try? JSONDecoder().decode(Config.self, from: data) { return config }
        // Fichier abîmé : mis de côté au lieu d'être écrasé.
        let aside = file.appendingPathExtension("illisible")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: file, to: aside)
        return Config()
    }

    func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let folder = Self.file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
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
                // En arrière-plan, rien ne presse.
                try? await Task.sleep(for: .seconds(NSApp?.isActive == true ? 2 : 6))
            }
        }
        // Une image a pu être changée dans Steam ou dans le Finder entre-temps.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll(); self?.refreshArt() }
        }
    }

    // MARK: - Compte et jeux

    var account: SteamAccount? { accounts.first { $0.id == config.account } ?? accounts.first }
    var selected: Shortcut? { games.first { $0.id == selection } }
    var hasKey: Bool { !config.apiKey.isEmpty }
    var pending: [ShortcutChange] { account.flatMap { config.pending[$0.id] } ?? [] }

    /// Pas pendant un enregistrement : il est destiné au compte affiché.
    var canSwitchAccount: Bool { filling == nil && !restarting && saving.isEmpty }
    var canAdd: Bool { account != nil && loadError == nil && !restarting }

    func use(account id: String) {
        guard canSwitchAccount else { return }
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

    private func artFiles(_ game: Shortcut) -> [ArtKind: Art] {
        guard let account else { return [:] }
        return Dictionary(uniqueKeysWithValues: ArtKind.allCases.compactMap { k in
            Steam.artFile(account, game, k).map { (k, Art(url: $0, date: Pictures.date($0))) }
        })
    }

    private func refreshArt() {
        let new = Dictionary(games.map { ($0.id, artFiles($0)) }, uniquingKeysWith: { a, _ in a })
        if new != art { art = new }
    }

    func missing(_ id: UInt32) -> [ArtKind] { ArtKind.allCases.filter { art[id]?[$0] == nil } }

    private func poll() {
        guard !restarting else { return }
        // La recherche précise passe en revue tous les processus : seulement
        // quand Steam semble fermé alors qu'il ne l'était pas, ou qu'on l'attend.
        var running = SteamProcess.seemsRunning
        if !running, steamRunning || hasPending { running = SteamProcess.isRunning }
        if running != steamRunning { steamRunning = running }
        if accounts.isEmpty {
            accounts = Steam.accounts()
            if !accounts.isEmpty { reload() }
        }
        if !running {
            // Steam relira tout à son prochain démarrage.
            if needsRestart { needsRestart = false }
            writePending()
        }
        if fileDate != stamp { reload() }
    }

    // MARK: - Modifications de la liste

    @ObservationIgnored private var lastWriteError: String?

    private func change(_ changes: [ShortcutChange]) {
        guard let account, !changes.isEmpty else { return }
        config.queue(changes, for: account.id)
        save()
        writePending()
        reload()
    }

    /// Écrit ce qui attend, pour tous les comptes, si Steam est fermé. Pendant
    /// un remplissage, tout est écrit d'un coup à la fin.
    private func writePending() {
        guard hasPending, filling == nil else { return }
        steamRunning = SteamProcess.isRunning
        guard !steamRunning else { return }
        do { try flush() } catch {
            // poll() réessaie : ne le dire qu'une fois.
            if lastWriteError != error.localizedDescription {
                lastWriteError = error.localizedDescription
                notice = .init(text: error.localizedDescription, isError: true)
            }
        }
    }

    /// Des modifications à écrire, sans celles d'un compte qui n'existe plus.
    private var hasPending: Bool { accounts.contains { config.pending[$0.id] != nil } }

    /// Un compte dont la liste est illisible n'empêche pas d'écrire les autres.
    private func flush() throws {
        var failure: Error?, written = false
        for a in accounts {
            guard let changes = config.pending[a.id] else { continue }
            do { try Steam.write(changes, to: a); config.pending[a.id] = nil; written = true } catch { failure = error }
        }
        if written { save(); reload() }
        if let failure { throw failure }
        lastWriteError = nil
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
            // Sans recherche d'images, le jeu a au moins son icône.
            Task { for c in changes { await saveOwnIcon(c.appid) } }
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
        if steamRunning { needsRestart = true }
        change([.remove(appid: id)])
    }

    func launch(_ game: Shortcut) { NSWorkspace.shared.open(game.launchURL) }

    func isWaiting(_ id: UInt32) -> Bool {
        pending.contains { if case .add(let a, _, _) = $0 { a == id } else { false } }
    }

    // MARK: - Images

    /// Enregistre une image hors du fil principal (une conversion peut être longue).
    private func store(_ data: Data, account: SteamAccount, id: UInt32, kind: ArtKind) async throws {
        guard games.contains(where: { $0.id == id }) else { return }
        let url = try await Task.detached(priority: .userInitiated) { try Steam.saveArt(account, id, kind, data) }.value
        // Le jeu a pu être retiré entre-temps.
        guard let i = games.firstIndex(where: { $0.id == id }) else { return Steam.removeArt(account, id, kind) }
        if SteamProcess.seemsRunning { needsRestart = true }
        if kind == .icon, games[i].icon != url.path {
            games[i].icon = url.path
            config.queue([.icon(appid: id, path: url.path)], for: account.id)
            save()
            writePending()
        }
        if let game = games.first(where: { $0.id == id }) { art[id] = artFiles(game) }
    }

    /// Lance un enregistrement, un seul à la fois par image.
    private func saving(_ id: UInt32, _ kind: ArtKind, _ data: @escaping () async throws -> Data) {
        guard let account, saving.insert(Job(appid: id, kind: kind)).inserted else { return }
        Task {
            defer { saving.remove(Job(appid: id, kind: kind)) }
            do { try await store(try await data(), account: account, id: id, kind: kind) }
            catch { notice = .init(text: error.localizedDescription, isError: true) }
        }
    }

    func apply(_ picture: SteamGridDB.Picture, to id: UInt32, _ kind: ArtKind) {
        saving(id, kind) { try await SteamGridDB.download(picture.url) }
    }

    /// Une image choisie sur le Mac.
    func apply(file: URL, to id: UInt32, _ kind: ArtKind) {
        // Lue tout de suite : l'accès au fichier choisi peut être temporaire.
        do {
            let data = try Data(contentsOf: file)
            saving(id, kind) { data }
        } catch { notice = .init(text: error.localizedDescription, isError: true) }
    }

    func useOwnIcon(_ id: UInt32) {
        guard let path = games.first(where: { $0.id == id })?.path else { return }
        guard let data = Pictures.fileIcon(path) else {
            notice = .init(text: "Le fichier du jeu est introuvable : son icône ne peut pas être lue.", isError: true)
            return
        }
        saving(id, .icon) { data }
    }

    /// L'icône du jeu lui-même, telle que le Finder la montre.
    @discardableResult
    private func saveOwnIcon(_ id: UInt32) async -> Bool {
        guard let account, let path = games.first(where: { $0.id == id })?.path, let data = Pictures.fileIcon(path) else { return false }
        return (try? await store(data, account: account, id: id, kind: .icon)) != nil
    }

    func removeArt(_ id: UInt32, _ kind: ArtKind) {
        guard let account else { return }
        Steam.removeArt(account, id, kind)
        if kind == .icon { change([.icon(appid: id, path: "")]) }
        if SteamProcess.seemsRunning { needsRestart = true }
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
            for (i, game) in targets.enumerated() {
                if Task.isCancelled { break }
                guard games.contains(where: { $0.id == game.id }) else { continue }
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
                        // Les images d'un jeu sont cherchées en même temps.
                        let key = config.apiKey, kinds = missing(game.id)
                        try await withThrowingTaskGroup(of: (ArtKind, Data)?.self) { group in
                            for kind in kinds {
                                group.addTask {
                                    guard let best = try await SteamGridDB.pictures(game: id, kind: kind, key: key).first else { return nil }
                                    return (kind, try await SteamGridDB.download(best.url))
                                }
                            }
                            // Une image en échec n'empêche pas d'enregistrer les autres.
                            var failure: Error?
                            while let result = await group.nextResult() {
                                do {
                                    guard let (kind, data) = try result.get(), !Task.isCancelled else { continue }
                                    // Choisie à la main pendant la recherche : on n'y touche pas.
                                    guard missing(game.id).contains(kind), !saving.contains(Job(appid: game.id, kind: kind)) else { continue }
                                    try await store(data, account: account, id: game.id, kind: kind)
                                    added += 1
                                } catch { failure = failure ?? error }
                            }
                            if let failure { throw failure }
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                    problems.append("\(game.name) : \(error.localizedDescription)")
                    if error as? SteamGridDB.Failure == .badKey { break }
                }
                // À défaut, l'icône du jeu lui-même.
                if missing(game.id).contains(.icon), await saveOwnIcon(game.id) { added += 1 }
            }
            let stopped = Task.isCancelled
            filling = nil
            writePending()
            let count = switch added { case 0: "Aucune image ajoutée."; case 1: "1 image ajoutée."; default: "\(added) images ajoutées." }
            notice = .init(text: ([(stopped ? "Arrêté. " : "") + count] + problems).joined(separator: "\n"), isError: !problems.isEmpty)
        }
    }

    func stopFilling() { fillTask?.cancel() }

    // MARK: - Redémarrer Steam

    /// Quitter l'appli pendant le redémarrage laisserait Steam fermé : elle
    /// attend la fin, puis se ferme.
    @ObservationIgnored var quitAfterRestart = false

    func restartSteam() {
        guard !restarting, filling == nil else { return }
        restarting = true
        Task {
            do {
                try await SteamProcess.quit()
                // Même si l'écriture échoue, Steam est rouvert.
                let result = Result { try flush() }
                needsRestart = false
                try await SteamProcess.open()
                try result.get()
                notice = .init(text: "Steam redémarre avec tes changements.", isError: false)
            } catch { notice = .init(text: error.localizedDescription, isError: true) }
            restarting = false
            steamRunning = SteamProcess.isRunning
            reload()
            if quitAfterRestart { NSApp.terminate(nil) }
        }
    }
}
