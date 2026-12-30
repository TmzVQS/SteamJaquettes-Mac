import Foundation

/// Le format VDF binaire de Steam (celui de `shortcuts.vdf`).
///
/// Chaque entrée est : un octet de type, un nom terminé par 0, puis la valeur.
/// Les textes sont gardés en octets bruts pour réécrire le fichier exactement
/// comme Steam l'a écrit.
enum VDF: Equatable {
    struct Entry: Equatable {
        var key: [UInt8]
        var value: VDF
        init(_ key: [UInt8], _ value: VDF) { self.key = key; self.value = value }
        init(_ key: String, _ value: VDF) { self.key = Array(key.utf8); self.value = value }
        func isNamed(_ name: String) -> Bool {
            String(decoding: key, as: UTF8.self).caseInsensitiveCompare(name) == .orderedSame
        }
    }

    case map([Entry])
    case string([UInt8])
    case int(Int32)
    /// Flottant (3), pointeur (4), couleur (6), entiers 64 bits (7 et 10) :
    /// jamais interprétés, seulement recopiés.
    case raw(type: UInt8, bytes: [UInt8])
    case wide([UInt8])

    static func text(_ s: String) -> VDF { .string(Array(s.utf8)) }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    // MARK: - Accès

    var entries: [Entry] {
        get { if case .map(let m) = self { return m } else { return [] } }
        set { self = .map(newValue) }
    }

    /// Valeur d'une clé, sans tenir compte des majuscules : selon les
    /// versions, Steam écrit « AppName » ou « appname ».
    subscript(key: String) -> VDF? {
        get { entries.first { $0.isNamed(key) }?.value }
        set {
            guard let newValue else { entries.removeAll { $0.isNamed(key) }; return }
            if let i = entries.firstIndex(where: { $0.isNamed(key) }) {
                entries[i].value = newValue
            } else {
                entries.append(Entry(key, newValue))
            }
        }
    }

    var bytes: [UInt8]? { if case .string(let b) = self { return b } else { return nil } }
    var string: String? { bytes.map { String(decoding: $0, as: UTF8.self) } }
    var int: Int32? { if case .int(let i) = self { return i } else { return nil } }

    // MARK: - Lecture

    private struct Reader {
        let data: [UInt8]
        var pos = 0

        mutating func take(_ n: Int) throws -> [UInt8] {
            guard pos + n <= data.count else { throw Failure("fin de fichier inattendue") }
            defer { pos += n }
            return Array(data[pos..<pos + n])
        }

        mutating func cString() throws -> [UInt8] {
            guard let end = data[pos...].firstIndex(of: 0) else { throw Failure("texte non terminé") }
            defer { pos = end + 1 }
            return Array(data[pos..<end])
        }

        mutating func wideString() throws -> [UInt8] {
            var out: [UInt8] = []
            while true {
                let pair = try take(2)
                if pair == [0, 0] { return out }
                out += pair
            }
        }

        /// Les entrées d'une liste jusqu'à l'octet 8 (ou, pour une racine
        /// sans terminaison, jusqu'à la fin du fichier).
        mutating func map(openEnded: Bool = false, depth: Int = 0) throws -> [Entry] {
            guard depth < 32 else { throw Failure("trop de listes imbriquées") }
            var out: [Entry] = []
            while true {
                if openEnded, pos == data.count { return out }
                let type = try take(1)[0]
                if type == 8 { return out }
                let key = try cString()
                let value: VDF
                switch type {
                case 0: value = .map(try map(depth: depth + 1))
                case 1: value = .string(try cString())
                case 2:
                    let b = try take(4)
                    value = .int(Int32(bitPattern: UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24))
                case 3, 4, 6: value = .raw(type: type, bytes: try take(4))
                case 5: value = .wide(try wideString())
                case 7, 10: value = .raw(type: type, bytes: try take(8))
                default: throw Failure("type d'entrée inconnu (\(type))")
                }
                out.append(Entry(key, value))
            }
        }
    }

    /// Lit un fichier entier. `closed` dit si la racine se termine par
    /// l'octet 8, comme Steam l'écrit.
    static func parse(_ data: Data) throws -> (root: VDF, closed: Bool) {
        var reader = Reader(data: [UInt8](data))
        if let m = try? reader.map(), reader.pos == data.count { return (.map(m), true) }
        reader.pos = 0
        let m = try reader.map(openEnded: true)
        guard reader.pos == data.count else { throw Failure("données en trop à la fin") }
        return (.map(m), false)
    }

    // MARK: - Écriture

    static func write(_ root: VDF, closed: Bool) -> Data {
        var out: [UInt8] = []
        write(root.entries, to: &out)
        if closed { out.append(8) }
        return Data(out)
    }

    private static func write(_ entries: [Entry], to out: inout [UInt8]) {
        func head(_ type: UInt8, _ key: [UInt8]) { out.append(type); out += key; out.append(0) }
        for e in entries {
            switch e.value {
            case .map(let m): head(0, e.key); write(m, to: &out); out.append(8)
            case .string(let s): head(1, e.key); out += s; out.append(0)
            case .int(let i): head(2, e.key); withUnsafeBytes(of: i.littleEndian) { out += $0 }
            case .raw(let type, let b): head(type, e.key); out += b
            case .wide(let b): head(5, e.key); out += b; out += [0, 0]
            }
        }
    }

    /// CRC-32 (IEEE), dont Steam tire l'identifiant des anciens raccourcis.
    static func crc32(_ data: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in data {
            crc ^= UInt32(b)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }
}
