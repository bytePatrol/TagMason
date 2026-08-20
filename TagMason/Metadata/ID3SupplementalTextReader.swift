import Foundation

/// Best-effort reader for well-formed ID3 text frames that are not exposed by
/// the high-level dependency. Unsupported frame encodings/features are skipped
/// rather than guessed; the preservation-first writer still carries them intact.
enum ID3SupplementalTextReader {
    static func read(from url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count >= 10,
              data.prefix(3) == Data("ID3".utf8) else { return [:] }
        let version = Int(data[3])
        guard version == 3 || version == 4,
              data[5] & 0xC0 == 0,
              let bodySize = synchsafe(data[6..<10]) else { return [:] }
        let bodyEnd = 10 + bodySize
        guard bodyEnd <= data.count else { return [:] }

        var values: [String: String] = [:]
        var cursor = 10
        while cursor + 10 <= bodyEnd {
            let idData = data[cursor..<(cursor + 4)]
            guard !idData.allSatisfy({ $0 == 0 }) else { break }
            guard let id = String(data: idData, encoding: .isoLatin1) else { break }
            let size: Int
            if version == 4 {
                guard let decoded = synchsafe(data[(cursor + 4)..<(cursor + 8)]) else { break }
                size = decoded
            } else {
                size = Int(data[cursor + 4]) << 24
                    | Int(data[cursor + 5]) << 16
                    | Int(data[cursor + 6]) << 8
                    | Int(data[cursor + 7])
            }
            guard size > 0, cursor + 10 + size <= bodyEnd else { break }
            let flags = UInt16(data[cursor + 8]) << 8 | UInt16(data[cursor + 9])
            if flags == 0 {
                let content = data.subdata(in: (cursor + 10)..<(cursor + 10 + size))
                if let value = decodeText(content), !value.isEmpty { values[id] = value }
            }
            cursor += 10 + size
        }
        return values
    }

    private static func decodeText(_ content: Data) -> String? {
        guard let encodingByte = content.first, content.count > 1 else { return nil }
        var payload = Data(content.dropFirst())
        let value: String?
        switch encodingByte {
        case 0:
            if let zero = payload.firstIndex(of: 0) { payload = payload.prefix(upTo: zero) }
            value = String(data: payload, encoding: .isoLatin1)
        case 1:
            while payload.count >= 2, payload.suffix(2) == Data([0, 0]) { payload.removeLast(2) }
            value = String(data: payload, encoding: .utf16)
        case 2:
            while payload.count >= 2, payload.suffix(2) == Data([0, 0]) { payload.removeLast(2) }
            value = String(data: payload, encoding: .utf16BigEndian)
        case 3:
            if let zero = payload.firstIndex(of: 0) { payload = payload.prefix(upTo: zero) }
            value = String(data: payload, encoding: .utf8)
        default:
            value = nil
        }
        return value?.trimmingCharacters(in: .controlCharacters)
    }

    private static func synchsafe(_ bytes: Data.SubSequence) -> Int? {
        guard bytes.count == 4, bytes.allSatisfy({ $0 & 0x80 == 0 }) else { return nil }
        return bytes.reduce(0) { ($0 << 7) | Int($1) }
    }
}
