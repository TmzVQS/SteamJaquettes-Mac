import Foundation

/// L'API de SteamGridDB (https://www.steamgriddb.com/api/v2). Une clé
/// personnelle, gratuite, est nécessaire.
enum SteamGridDB {
    static let keyPage = URL(string: "https://www.steamgriddb.com/profile/preferences/api")!

    private static let base: String = {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["JAQUETTES_API"] { return test }
        #endif
        return "https://www.steamgriddb.com/api/v2"
    }()

    struct Game: Decodable, Identifiable, Hashable {
        let id: Int
        let name: String
        var release_date: Int?
        var verified: Bool?
        var year: Int? {
            release_date.flatMap { $0 > 0 ? Calendar.current.component(.year, from: Date(timeIntervalSince1970: TimeInterval($0))) : nil }
        }
    }

    struct Picture: Decodable, Identifiable, Hashable {
        struct Author: Decodable, Hashable { var name: String? }
        let id: Int
        let url: URL
        let thumb: URL
        var width: Int?
        var height: Int?
        var author: Author?
    }

    enum Failure: LocalizedError, Equatable {
        case noKey, badKey, notFound, tooFast, other(String)
        var errorDescription: String? {
            switch self {
            case .noKey: "Il faut une clé SteamGridDB (dans les réglages)."
            case .badKey: "SteamGridDB refuse la clé : vérifie-la dans les réglages."
            case .notFound: "Introuvable sur SteamGridDB."
            case .tooFast: "SteamGridDB demande de ralentir : réessaie dans un instant."
            case .other(let text): text
            }
        }
    }

    private struct Response<T: Decodable>: Decodable { let success: Bool; let data: T? }

    #if DEBUG
    /// Un faux site, pour les tests.
    nonisolated(unsafe) static var testProtocol: AnyClass?
    #endif

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.urlCache = URLCache(memoryCapacity: 2 << 20, diskCapacity: 200 << 20)
        c.httpAdditionalHeaders = ["User-Agent": "SteamJaquettes"]
        #if DEBUG
        if let testProtocol { c.protocolClasses = [testProtocol] }
        #endif
        return URLSession(configuration: c)
    }()

    private static func get<T: Decodable>(_ path: String, key: String) async throws -> T {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw Failure.noKey }
        guard let url = URL(string: base + path) else { throw Failure.notFound }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        var data = Data(), response = URLResponse(), attempt = 0
        while true {
            do { (data, response) = try await session.data(for: request) }
            catch { try Task.checkCancellation(); throw Failure.other("SteamGridDB ne répond pas (\(error.localizedDescription))") }
            // Trop de demandes, ou panne passagère : on patiente un peu.
            guard let http = response as? HTTPURLResponse, http.statusCode == 429 || http.statusCode >= 500, attempt < 2 else { break }
            attempt += 1
            let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? Double(2 * attempt)
            try await Task.sleep(for: .seconds(min(max(wait, 1), 15)))
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401, 403: throw Failure.badKey
        case 404: throw Failure.notFound
        case 429: throw Failure.tooFast
        case let code: throw Failure.other("SteamGridDB a répondu par une erreur (code \(code)).")
        }
        guard let body = try? JSONDecoder().decode(Response<T>.self, from: data), body.success, let result = body.data else {
            throw Failure.other("Réponse illisible de SteamGridDB.")
        }
        return result
    }

    static func search(_ term: String, key: String) async throws -> [Game] {
        let term = term.trimmingCharacters(in: .whitespaces)
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        allowed.insert(charactersIn: "-_.~")
        guard !term.isEmpty, let escaped = term.addingPercentEncoding(withAllowedCharacters: allowed) else { return [] }
        return try await get("/search/autocomplete/\(escaped)", key: key)
    }

    static let pageSize = 50

    /// Les images d'un jeu, les mieux notées d'abord. Images fixes seulement,
    /// sans contenu adulte ni humoristique.
    static func pictures(game: Int, kind: ArtKind, page: Int = 0, key: String) async throws -> [Picture] {
        let (path, extra) = switch kind {
        case .cover: ("grids", "&dimensions=600x900,342x482,660x930&mimes=image/png,image/jpeg")
        case .wide: ("grids", "&dimensions=920x430,460x215&mimes=image/png,image/jpeg")
        case .hero: ("heroes", "&mimes=image/png,image/jpeg")
        case .logo: ("logos", "&mimes=image/png")
        case .icon: ("icons", "&mimes=image/png,image/vnd.microsoft.icon")
        }
        do {
            return try await get("/\(path)/game/\(game)?types=static&nsfw=false&humor=false&epilepsy=false&page=\(page)\(extra)", key: key)
        } catch Failure.notFound { return [] }
    }

    static func download(_ url: URL) async throws -> Data {
        #if !DEBUG
        guard url.scheme == "https" else { throw Failure.other("Adresse d'image invalide.") }
        #endif
        let (data, response) = try await session.data(from: url)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.other("Téléchargement impossible (code \(code)).") }
        guard data.count <= 30 << 20 else { throw Failure.other("Image trop lourde.") }
        return data
    }

    // MARK: - Noms

    /// Le nom à chercher : sans les préfixes de tri (« z », « zz »), les ™ ®,
    /// ni les tirets que le Finder impose à la place des deux-points.
    static func searchTerm(_ name: String) -> String {
        var words = name.precomposedStringWithCanonicalMapping.filter { !"™®©".contains($0) }.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0 != "-" }
        while words.count > 1, words[0].count <= 3, words[0].allSatisfy({ $0 == "z" || $0 == "Z" }) { words.removeFirst() }
        return words.joined(separator: " ")
    }

    private static func simplified(_ name: String) -> String {
        String(name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    /// Le bon jeu parmi les résultats : le même nom si possible, sinon le premier.
    static func best(_ games: [Game], for term: String) -> Game? {
        let wanted = simplified(term)
        return games.first { simplified($0.name) == wanted } ?? games.first
    }
}
