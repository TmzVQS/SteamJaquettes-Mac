import Foundation

/// Un programme qu'on peut ajouter à Steam.
struct Candidate: Identifiable, Hashable {
    let path: String
    var name: String
    var id: String { path }

    init(_ url: URL) {
        path = url.standardizedFileURL.path
        // Le Finder écrit « é » en deux signes (e + accent) ; Steam et SteamGridDB, en un seul.
        name = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
    }
}

enum GameFinder {
    /// Ce que Steam pour Mac peut lancer, ou confier à un outil comme CrossOver.
    static func isProgram(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["app", "exe", "command", "sh"].contains(ext) { return true }
        var folder: ObjCBool = false
        return ext.isEmpty && FileManager.default.fileExists(atPath: url.path, isDirectory: &folder)
            && !folder.boolValue && FileManager.default.isExecutableFile(atPath: url.path)
    }

    /// Des fichiers ou dossiers choisis : les programmes tels quels, et pour
    /// un dossier, les applications rangées dedans.
    static func expand(_ urls: [URL]) -> [Candidate] {
        urls.flatMap { url in isProgram(url) ? [Candidate(url)] : apps(in: url) }
    }

    /// Les applications d'un dossier, et de ses sous-dossiers directs : un jeu
    /// est souvent rangé dans un dossier à son nom.
    static func apps(in folder: URL) -> [Candidate] { apps(in: folder, deeper: true) }

    private static func apps(in folder: URL, deeper: Bool) -> [Candidate] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return files.flatMap { file -> [Candidate] in
            if file.pathExtension.lowercased() == "app" { return [Candidate(file)] }
            guard deeper, (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return [] }
            return apps(in: file, deeper: false)
        }
    }

    /// Les jeux trouvés sur ce Mac : tout ce qui est dans les dossiers de
    /// jeux, et dans Applications, ce qui se déclare comme un jeu.
    static func suggestions(folders: [URL], alreadyInSteam: Set<String>) -> [Candidate] {
        let general = [URL(fileURLWithPath: "/Applications"),
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        func sorted(_ list: [Candidate]) -> [Candidate] { list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        // Les dossiers de jeux d'abord : c'est là que sont les vrais jeux.
        let found = sorted(folders.filter { !general.contains($0.standardizedFileURL) }.flatMap(apps))
            + sorted(general.flatMap(apps).filter { declaresGame($0.path) })
        var seen = alreadyInSteam
        return found.filter { seen.insert($0.path).inserted }
    }

    private static func declaresGame(_ path: String) -> Bool {
        let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
        // Steam lui-même et les lanceurs ne sont pas des jeux.
        if (info?["CFBundleIdentifier"] as? String) == "com.valvesoftware.steam" { return false }
        return (info?["LSApplicationCategoryType"] as? String)?.hasSuffix("games") == true
    }
}
