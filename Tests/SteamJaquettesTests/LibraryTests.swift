import AppKit
import XCTest
@testable import SteamJaquettes

/// Un faux SteamGridDB, sans réseau.
final class FakeSite: URLProtocol {
    nonisolated(unsafe) static var answer: (URL) -> (Int, Data) = { _ in (404, Data()) }
    nonisolated(unsafe) static var delay = 0.02
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [String] = []
    static var requests: [String] { lock.withLock { seen } }
    static func reset() { lock.withLock { seen = [] }; delay = 0.02 }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        Self.lock.withLock { Self.seen.append(url.path) }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.delay) { [self] in
            let (code, data) = Self.answer(url)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Retry-After": "1"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    static let png: Data = {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }()

    static func normal(_ url: URL) -> (Int, Data) {
        if url.host == "img.test" { return (200, png) }
        if url.path.contains("/search/") { return (200, Data(#"{"success":true,"data":[{"id":7,"name":"Jeu"}]}"#.utf8)) }
        return (200, Data(#"{"success":true,"data":[{"id":1,"url":"https://img.test/a.png","thumb":"https://img.test/a.png"}]}"#.utf8))
    }
}

@MainActor
final class LibraryTests: XCTestCase {
    private var folder: URL!
    private func account(_ id: String) -> SteamAccount { SteamAccount(id: id, name: "", folder: folder.appendingPathComponent("steam/userdata/\(id)")) }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("jaquettes-\(UUID().uuidString)")
        for id in ["1", "2"] { try FileManager.default.createDirectory(at: account(id).config, withIntermediateDirectories: true) }
        setenv("JAQUETTES_STEAM", folder.appendingPathComponent("steam").path, 1)
        setenv("JAQUETTES_CONFIG", folder.appendingPathComponent("config.json").path, 1)
        unsetenv("JAQUETTES_OUVERT")
        SteamGridDB.testProtocol = FakeSite.self
        FakeSite.reset()
        FakeSite.answer = FakeSite.normal
        var config = Config()
        config.apiKey = "essai"
        config.account = "1"
        try config.save()
    }
    override func tearDown() async throws {
        for name in ["JAQUETTES_STEAM", "JAQUETTES_CONFIG", "JAQUETTES_OUVERT"] { unsetenv(name) }
        try FileManager.default.removeItem(at: folder)
    }

    private func wait(_ what: String, _ seconds: Double = 8, _ ok: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !ok() {
            if Date() > end { return XCTFail("jamais arrivé : \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    private func candidates(_ n: Int) -> [Candidate] { (0..<n).map { Candidate(URL(fileURLWithPath: "/Jeux/Jeu \($0).app")) } }
    private func file(_ a: SteamAccount, _ name: String = "shortcuts.vdf") -> Data? { try? Data(contentsOf: a.config.appendingPathComponent(name)) }

    func testAddAndFill() async throws {
        let library = Library()
        library.add(candidates(3), fill: true)
        let before = try XCTUnwrap(file(account("1")))
        try await wait("remplissage") { library.filling == nil }
        XCTAssertEqual(library.games.count, 3)
        XCTAssertTrue(library.games.allSatisfy { library.missing($0.id).isEmpty })
        XCTAssertEqual(library.notice?.text, "15 images ajoutées.")
        XCTAssertNil(library.config.pending["1"])
        XCTAssertTrue(try Steam.games(account("1")).allSatisfy { $0.icon.hasSuffix("_icon.png") })
        // Une seule écriture pour tout le remplissage : la copie est celle d'avant.
        XCTAssertEqual(file(account("1"), "shortcuts.vdf.jaquettes-precedent"), before)
    }

    func testOneFailureKeepsTheOthers() async throws {
        FakeSite.answer = { $0.path.contains("/heroes/") ? (400, Data()) : FakeSite.normal($0) }
        let library = Library()
        library.add(candidates(1), fill: true)
        try await wait("remplissage") { library.filling == nil }
        XCTAssertEqual(library.missing(library.games[0].id), [.hero])
        XCTAssertEqual(library.notice?.isError, true)
    }

    func testWaitsWhenTheSiteAsksTo() async throws {
        nonisolated(unsafe) var refusals = 1
        FakeSite.answer = { url in
            if url.path.contains("/search/"), refusals > 0 { refusals -= 1; return (429, Data()) }
            return FakeSite.normal(url)
        }
        let found = try await SteamGridDB.search("Jeu", key: "essai")
        XCTAssertEqual(found.first?.id, 7)
    }

    func testNothingIsWrittenWhileSteamIsOpen() async throws {
        setenv("JAQUETTES_OUVERT", "1", 1)
        let library = Library()
        library.add(candidates(2), fill: true)
        try await wait("remplissage") { library.filling == nil }
        XCTAssertNil(file(account("1")))
        XCTAssertTrue(library.needsRestart)
        XCTAssertEqual(library.pending.count, 4)
        library.remove(library.games[0].id)
        XCTAssertEqual(library.pending.count, 2)
        unsetenv("JAQUETTES_OUVERT")
        try await wait("écriture à la fermeture de Steam", 10) { library.pending.isEmpty }
        XCTAssertEqual(try Steam.games(account("1")).map(\.name), ["Jeu 1"])
    }

    func testOtherAccountIsWrittenToo() async throws {
        setenv("JAQUETTES_OUVERT", "1", 1)
        let library = Library()
        library.add(candidates(1), fill: false)
        library.use(account: "2")
        XCTAssertTrue(library.games.isEmpty)
        unsetenv("JAQUETTES_OUVERT")
        try await wait("écriture du compte 1", 10) { library.config.pending.isEmpty }
        XCTAssertEqual(try Steam.games(account("1")).count, 1)
        XCTAssertNil(file(account("2")))
    }

    /// Une liste illisible n'est ni écrasée ni réessayée en réécrivant les réglages.
    func testDamagedListBlocksNothingElse() async throws {
        var config = Config.load()
        config.pending = ["1": [.add(appid: 9, name: "A", path: "/a.app")], "2": [.add(appid: 9, name: "B", path: "/b.app")], "parti": [.remove(appid: 3)]]
        try config.save()
        let damaged = Data([0, 1, 2, 3])
        try damaged.write(to: account("1").shortcuts)
        let library = Library()
        XCTAssertEqual(try Steam.games(account("2")).map(\.name), ["B"])
        XCTAssertEqual(file(account("1")), damaged)
        XCTAssertFalse(library.canAdd)
        XCTAssertEqual(library.pending.count, 1)
        let date = try XCTUnwrap(Pictures.date(Config.file))
        try await Task.sleep(for: .seconds(7))
        XCTAssertEqual(Pictures.date(Config.file), date)
    }

    func testRotatedPhotoAndLargestIcon() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: { () -> Data in
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            return r.representation(using: .png, properties: [:])!
        }()))
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(rep.cgImage), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let ready = try XCTUnwrap(Pictures.steamReady(out as Data, pngOnly: false))
        let turned = try XCTUnwrap(NSBitmapImageRep(data: ready.data))
        XCTAssertEqual([turned.pixelsWide, turned.pixelsHigh], [20, 40])

        let ico = NSMutableData()
        let icons = try XCTUnwrap(CGImageDestinationCreateWithData(ico, "com.microsoft.ico" as CFString, 2, nil))
        for side in [16, 64] {
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            CGImageDestinationAddImage(icons, try XCTUnwrap(r.cgImage), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(icons))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(ico, nil))
        XCTAssertEqual(Pictures.render(source, max: 512)?.width, 64)
    }

    func testGameRemovedDuringDownload() async throws {
        let library = Library()
        library.add(candidates(1), fill: false)
        FakeSite.delay = 0.3
        let id = library.games[0].id
        library.apply(.init(id: 1, url: URL(string: "https://img.test/a.png")!, thumb: URL(string: "https://img.test/a.png")!), to: id, .cover)
        library.remove(id)
        try await wait("fin du téléchargement") { library.saving.isEmpty }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: account("1").grid.path)) ?? []
        XCTAssertEqual(left, [])
    }

    func testStopKeepsWhatIsDone() async throws {
        FakeSite.delay = 0.1
        let library = Library()
        library.add(candidates(5), fill: true)
        try await wait("premier jeu") { library.missing(library.games[0].id).isEmpty }
        library.stopFilling()
        try await wait("arrêt") { library.filling == nil }
        XCTAssertTrue(library.notice?.text.hasPrefix("Arrêté.") == true)
        XCTAssertFalse(try XCTUnwrap(Steam.games(account("1")).first).icon.isEmpty)
        XCTAssertNil(library.config.pending["1"])
    }

    func testConfigSurvivesDamage() throws {
        try Data(#"{"apiKey":"clé","pending":{"1":"n'importe quoi"},"futur":3}"#.utf8).write(to: Config.file)
        XCTAssertEqual(Config.load().apiKey, "clé")
        try Data("{abîmé".utf8).write(to: Config.file)
        XCTAssertEqual(Config.load(), Config())
        XCTAssertTrue(FileManager.default.fileExists(atPath: Config.file.path + ".illisible"))
    }

    func testNestedGamesAndQuotedPaths() throws {
        for p in ["A.app/Contents/B.app", "Dossier/C.app", "Dossier/Loin/D.app"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("Jeux/\(p)"), withIntermediateDirectories: true)
        }
        XCTAssertEqual(Set(GameFinder.apps(in: folder.appendingPathComponent("Jeux")).map(\.name)), ["A", "C"])
        XCTAssertEqual(Shortcut(appid: 1, name: "", exe: "\"/a b/c.app\" -x", icon: "").path, "/a b/c.app")
    }
}
