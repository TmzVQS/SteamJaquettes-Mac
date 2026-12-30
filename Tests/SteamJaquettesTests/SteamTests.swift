import AppKit
import XCTest
@testable import SteamJaquettes

final class SteamTests: XCTestCase {
    private var folder: URL!
    private var account: SteamAccount!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("jaquettes-\(UUID().uuidString)")
        account = SteamAccount(id: "1", name: "Essai", folder: folder)
        try FileManager.default.createDirectory(at: account.config, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    /// Un fichier comme Steam l'écrit, avec un champ que l'appli ne connaît pas.
    private func sample() -> Data {
        var d = Data([0]) + Data("shortcuts\0".utf8)
        d += [0] + Data("0\0".utf8)
        d += [2] + Data("appid\0".utf8) + [0x55, 0xcc, 0xf1, 0xf4]
        d += [1] + Data("AppName\0Jeu été\0".utf8)
        d += [1] + Data("Exe\0\"/Jeux/Jeu.app\"\0".utf8)
        d += [1] + Data("icon\0\0".utf8)
        d += [7] + Data("Inconnu\0".utf8) + [1, 2, 3, 4, 5, 6, 7, 8]
        d += [0] + Data("tags\0".utf8) + [1] + Data("0\0favori\0".utf8) + [8]
        return d + [8, 8, 8]
    }

    func testRoundTrip() throws {
        let (root, closed) = try VDF.parse(sample())
        XCTAssertTrue(closed)
        XCTAssertEqual(VDF.write(root, closed: closed), sample())
    }

    func testTruncatedFilesNeverCrash() {
        let d = sample()
        for n in 0..<d.count { _ = try? VDF.parse(d.prefix(n)) }
    }

    func testCRC() { XCTAssertEqual(VDF.crc32(Array("123456789".utf8)), 0xCBF4_3926) }

    func testAddKeepsTheRestUntouched() throws {
        try sample().write(to: account.shortcuts)
        let id = Steam.newAppID(path: "/Jeux/B.app", name: "B", taken: [])
        try Steam.write([.add(appid: id, name: "B", path: "/Jeux/B.app"), .icon(appid: id, path: "/i.png")], to: account)

        let (before, _) = try VDF.parse(sample()), (after, _) = try VDF.parse(Data(contentsOf: account.shortcuts))
        XCTAssertEqual(after["shortcuts"]?["0"], before["shortcuts"]?["0"])
        let added = try XCTUnwrap(after["shortcuts"]?["1"])
        XCTAssertEqual(added["Exe"]?.string, "\"/Jeux/B.app\"")
        XCTAssertEqual(added["StartDir"]?.string, "/Jeux/")
        XCTAssertEqual(added["icon"]?.string, "/i.png")
        XCTAssertEqual(added["appid"]?.int, Int32(bitPattern: id))
        XCTAssertNotEqual(id & 0x8000_0000, 0)
        // La sauvegarde est l'original, et le reste aux écritures suivantes.
        try Steam.write([.remove(appid: id)], to: account)
        XCTAssertEqual(try Data(contentsOf: account.shortcuts), sample())
        XCTAssertEqual(try Data(contentsOf: account.config.appendingPathComponent("shortcuts.vdf.jaquettes-sauvegarde")), sample())
    }

    func testRemoveRenumbers() throws {
        try Steam.write([.add(appid: 0x8000_0001, name: "A", path: "/A.app"), .add(appid: 0x8000_0002, name: "B", path: "/B.app"),
                         .remove(appid: 0x8000_0001), .rename(appid: 0x8000_0002, name: "C")], to: account)
        let list = try VDF.parse(Data(contentsOf: account.shortcuts)).root["shortcuts"]!
        XCTAssertEqual(list.entries.count, 1)
        XCTAssertEqual(list["0"]?["AppName"]?.string, "C")
        XCTAssertEqual(list["0"]?["StartDir"]?.string, "/")
    }

    func testDamagedFileIsNotOverwritten() throws {
        let broken = sample().prefix(60)
        try broken.write(to: account.shortcuts)
        XCTAssertThrowsError(try Steam.write([.add(appid: 1, name: "A", path: "/A.app")], to: account))
        XCTAssertEqual(try Data(contentsOf: account.shortcuts), broken)
    }

    func testArtReplacesOtherFormat() throws {
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let png = rep.representation(using: .png, properties: [:])!, jpg = rep.representation(using: .jpeg, properties: [:])!
        let game = Shortcut(appid: 42, name: "", exe: "", icon: "")
        XCTAssertEqual(try Steam.saveArt(account, 42, .cover, jpg).lastPathComponent, "42p.jpg")
        XCTAssertEqual(try Steam.saveArt(account, 42, .cover, png).lastPathComponent, "42p.png")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: account.grid.path), ["42p.png"])
        XCTAssertEqual(Steam.artFile(account, game, .cover)?.lastPathComponent, "42p.png")
        XCTAssertNil(Steam.artFile(account, game, .wide))
        // Un format que Steam ne lit pas devient un PNG.
        XCTAssertEqual(try Steam.saveArt(account, 42, .hero, image.tiffRepresentation!).lastPathComponent, "42_hero.png")
        XCTAssertThrowsError(try Steam.saveArt(account, 42, .logo, Data("non".utf8)))
    }

    func testPersonaNames() throws {
        let c = folder.appendingPathComponent("config/loginusers.vdf")
        try "\"users\"\n{\n\t\"76561197960265738\"\n\t{\n\t\t\"AccountName\"\t\t\"x\"\n\t\t\"PersonaName\"\t\t\"L\\\"ami\"\n\t}\n}\n".write(to: c, atomically: true, encoding: .utf8)
        XCTAssertEqual(Steam.personaNames(root: folder), [10: "L\"ami"])
    }

    func testSearchTerm() {
        XCTAssertEqual(SteamGridDB.searchTerm("zz Mon Jeu"), "Mon Jeu")
        XCTAssertEqual(SteamGridDB.searchTerm("Zelda"), "Zelda")
        XCTAssertEqual(SteamGridDB.searchTerm("Saga™ - Le Début "), "Saga Le Début")
        // « é » écrit en deux signes, comme dans les noms de fichiers.
        XCTAssertEqual(Array(SteamGridDB.searchTerm("Bore\u{301}al").utf8), Array("Bor\u{E9}al".utf8))
        XCTAssertEqual(Array(Candidate(URL(fileURLWithPath: "/Jeux/Bore\u{301}al.app")).name.utf8), Array("Bor\u{E9}al".utf8))
        let games = [SteamGridDB.Game(id: 1, name: "Saga II"), .init(id: 2, name: "Saga: Le début")]
        XCTAssertEqual(SteamGridDB.best(games, for: "Saga Le Début")?.id, 2)
        XCTAssertEqual(SteamGridDB.best(games, for: "autre")?.id, 1)
    }

    /// Relit le vrai fichier de ce Mac, sans jamais y écrire.
    func testRealFilesRoundTrip() throws {
        for a in Steam.accounts() {
            guard let data = try? Data(contentsOf: a.shortcuts) else { continue }
            let (root, closed) = try VDF.parse(data)
            XCTAssertEqual(VDF.write(root, closed: closed), data)
        }
    }
}
