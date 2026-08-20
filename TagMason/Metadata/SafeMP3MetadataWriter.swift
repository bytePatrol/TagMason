import Foundation
import ID3TagEditor
import OSLog

/// A deliberately constrained ID3v2 writer. It rewrites only requested common
/// frames, carries every other frame forward verbatim, and never decodes or
/// re-encodes the MPEG payload.
public struct SafeMP3MetadataWriter: AudioMetadataWriting {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TagMason", category: "FileWriting")

    public init() {}

    public func write(metadata: AudioMetadata, changes: PendingChanges, to url: URL) async throws {
        try await Task.detached(priority: .utility) {
            try Self.writeSynchronously(metadata: metadata, changes: changes, to: url)
        }.value
    }

    static func writeSynchronously(metadata: AudioMetadata, changes: PendingChanges, to url: URL) throws {
        guard url.pathExtension.lowercased() == "mp3" else { throw MetadataWriteError.unsupportedFile }
        guard FileManager.default.fileExists(atPath: url.path) else { throw MetadataWriteError.sourceMissing }
        guard FileManager.default.isWritableFile(atPath: url.path) else { throw MetadataWriteError.permissionDenied }
        guard !changes.isEmpty else { return }

        let source = try Data(contentsOf: url, options: .mappedIfSafe)
        let output = try renderUpdatedData(source: source, metadata: metadata, changes: changes)
        let sourceAttributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent(".tagmason-\(UUID().uuidString).tmp.mp3")

        do {
            try output.write(to: temporaryURL, options: .withoutOverwriting)
            if let permissions = sourceAttributes?[.posixPermissions] {
                try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: temporaryURL.path)
            }

            let written = try Data(contentsOf: temporaryURL, options: .mappedIfSafe)
            guard written == output else {
                throw MetadataWriteError.validationFailed("temporary-file bytes differ")
            }
            try validateRenderedData(written, against: source)
            _ = try ID3TagEditor().read(from: temporaryURL.path)

            do {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporaryURL)
            } catch {
                throw MetadataWriteError.replacementFailed(error.localizedDescription)
            }
            Self.logger.info("Safely wrote metadata to one MP3 file")
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    static func renderUpdatedData(
        source: Data,
        metadata: AudioMetadata,
        changes: PendingChanges
    ) throws -> Data {
        let parsed = try ParsedID3Tag.parse(source)
        guard containsMPEGFrameSync(source, startingAt: parsed.audioStart) else {
            throw MetadataWriteError.invalidMP3
        }

        let groups = touchedGroups(for: changes)
        var emitted = Set<FrameGroup>()
        var frameBytes = Data()

        for frame in parsed.frames {
            guard let group = FrameGroup(frameID: frame.id), groups.contains(group) else {
                frameBytes.append(frame.raw)
                continue
            }

            if group == .comment, !frame.isDefaultComment {
                frameBytes.append(frame.raw)
                continue
            }

            if emitted.insert(group).inserted,
               let replacement = try replacementFrame(for: group, metadata: metadata, version: parsed.version) {
                frameBytes.append(replacement)
            }
        }

        for group in FrameGroup.allCases where groups.contains(group) && !emitted.contains(group) {
            if let replacement = try replacementFrame(for: group, metadata: metadata, version: parsed.version) {
                frameBytes.append(replacement)
            }
        }

        let originalBodySize = parsed.audioStart == 0 ? 0 : parsed.audioStart - 10
        let paddingCount = frameBytes.count <= originalBodySize
            ? originalBodySize - frameBytes.count
            : 1_024
        frameBytes.append(Data(repeating: 0, count: paddingCount))

        guard frameBytes.count <= 0x0FFF_FFFF else {
            throw MetadataWriteError.malformedTag("tag exceeds the ID3 size limit")
        }

        var output = Data("ID3".utf8)
        output.append(contentsOf: [UInt8(parsed.version), 0, parsed.headerFlags])
        output.append(contentsOf: synchsafe(frameBytes.count))
        output.append(frameBytes)
        output.append(source.subdata(in: parsed.audioStart..<source.count))

        try validateRenderedData(output, against: source)
        return output
    }

    private static func validateRenderedData(_ output: Data, against source: Data) throws {
        let before = try ParsedID3Tag.parse(source)
        let after = try ParsedID3Tag.parse(output)
        let originalPayload = source.subdata(in: before.audioStart..<source.count)
        let updatedPayload = output.subdata(in: after.audioStart..<output.count)
        guard originalPayload == updatedPayload else {
            throw MetadataWriteError.validationFailed("MPEG audio payload changed")
        }
        guard containsMPEGFrameSync(output, startingAt: after.audioStart) else {
            throw MetadataWriteError.validationFailed("MPEG stream is no longer recognizable")
        }
    }

    private static func touchedGroups(for changes: PendingChanges) -> Set<FrameGroup> {
        var groups = Set(changes.touchedFields.map(FrameGroup.init(field:)))
        if changes.artworkEdit != nil { groups.insert(.artwork) }
        return groups
    }

    private static func replacementFrame(
        for group: FrameGroup,
        metadata: AudioMetadata,
        version: Int
    ) throws -> Data? {
        let value: String?
        switch group {
        case .title: value = nonempty(metadata.title)
        case .artist: value = nonempty(metadata.artist)
        case .album: value = nonempty(metadata.album)
        case .albumArtist: value = nonempty(metadata.albumArtist)
        case .track:
            if metadata.trackNumber == nil, metadata.totalTracks != nil {
                throw MetadataWriteError.valueOutOfRange("Total Tracks (a track number is required)")
            }
            value = partOfTotal(
                part: metadata.value(for: .trackNumber),
                total: metadata.value(for: .totalTracks)
            )
        case .disc:
            if metadata.discNumber == nil, metadata.totalDiscs != nil {
                throw MetadataWriteError.valueOutOfRange("Total Discs (a disc number is required)")
            }
            value = partOfTotal(
                part: metadata.value(for: .discNumber),
                total: metadata.value(for: .totalDiscs)
            )
        case .year:
            if let year = metadata.year {
                guard (1...9_999).contains(year) else { throw MetadataWriteError.valueOutOfRange("Year") }
                value = metadata.value(for: .year)
            } else {
                value = nil
            }
        case .genre: value = nonempty(metadata.genre)
        case .composer: value = nonempty(metadata.composer)
        case .comment:
            guard let comment = nonempty(metadata.comment) else { return nil }
            return makeCommentFrame(value: comment, version: version)
        case .grouping: value = nonempty(metadata.grouping)
        case .bpm:
            if let bpm = metadata.bpm {
                guard (1...999).contains(bpm) else { throw MetadataWriteError.valueOutOfRange("BPM") }
                value = metadata.value(for: .bpm)
            } else {
                value = nil
            }
        case .copyright: value = nonempty(metadata.copyright)
        case .publisher: value = nonempty(metadata.publisher)
        case .encoder: value = nonempty(metadata.encoder)
        case .isrc: value = nonempty(metadata.isrc)
        case .sortTitle: value = nonempty(metadata.sortTitle)
        case .sortArtist: value = nonempty(metadata.sortArtist)
        case .sortAlbum: value = nonempty(metadata.sortAlbum)
        case .sortAlbumArtist: value = nonempty(metadata.sortAlbumArtist)
        case .artwork:
            guard let artwork = metadata.primaryArtwork else { return nil }
            let validated = try EmbeddedArtwork.imported(from: artwork.data)
            return makeArtworkFrame(validated, version: version)
        }

        guard let value else { return nil }
        return makeTextFrame(id: group.frameID(version: version), value: value, version: version)
    }

    private static func nonempty(_ value: String) -> String? {
        value.isEmpty ? nil : value
    }

    private static func partOfTotal(part: String, total: String) -> String? {
        guard !part.isEmpty else { return nil }
        return total.isEmpty ? part : "\(part)/\(total)"
    }

    private static func makeTextFrame(id: String, value: String, version: Int) -> Data {
        let content: Data
        if version == 4 {
            var bytes = Data([3])
            bytes.append(Data(value.utf8))
            content = bytes
        } else {
            var bytes = Data([1, 0xFF, 0xFE])
            bytes.append(value.data(using: .utf16LittleEndian) ?? Data())
            content = bytes
        }
        return makeFrame(id: id, content: content, version: version)
    }

    private static func makeCommentFrame(value: String, version: Int) -> Data {
        var content: Data
        if version == 4 {
            content = Data([3])
            content.append(Data("eng".utf8))
            content.append(0)
            content.append(Data(value.utf8))
        } else {
            content = Data([1])
            content.append(Data("eng".utf8))
            content.append(contentsOf: [0xFF, 0xFE, 0, 0, 0xFF, 0xFE])
            content.append(value.data(using: .utf16LittleEndian) ?? Data())
        }
        return makeFrame(id: "COMM", content: content, version: version)
    }

    private static func makeArtworkFrame(_ artwork: EmbeddedArtwork, version: Int) -> Data {
        // An empty ISO-8859-1 description is valid in both ID3v2.3 and v2.4.
        var content = Data([0])
        content.append(Data(artwork.format.mimeType.utf8))
        content.append(0)
        content.append(0x03) // Front cover.
        content.append(0) // Empty description terminator.
        content.append(artwork.data)
        return makeFrame(id: "APIC", content: content, version: version)
    }

    private static func makeFrame(id: String, content: Data, version: Int) -> Data {
        var frame = Data(id.utf8)
        if version == 4 {
            frame.append(contentsOf: synchsafe(content.count))
        } else {
            let count = UInt32(content.count).bigEndian
            withUnsafeBytes(of: count) { frame.append(contentsOf: $0) }
        }
        frame.append(contentsOf: [0, 0])
        frame.append(content)
        return frame
    }

    private static func synchsafe(_ value: Int) -> [UInt8] {
        [
            UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)
        ]
    }

    private static func containsMPEGFrameSync(_ data: Data, startingAt offset: Int) -> Bool {
        guard offset >= 0, offset + 1 < data.count else { return false }
        let end = min(data.count - 1, offset + 65_536)
        guard offset < end else { return false }
        for index in offset..<end where data[index] == 0xFF && (data[index + 1] & 0xE0) == 0xE0 {
            return true
        }
        return false
    }
}

private enum FrameGroup: CaseIterable, Hashable {
    case title, artist, album, albumArtist, track, disc, year, genre, composer, comment
    case grouping, bpm, copyright, publisher, encoder, isrc
    case sortTitle, sortArtist, sortAlbum, sortAlbumArtist
    case artwork

    init(field: MetadataField) {
        switch field {
        case .title: self = .title
        case .artist: self = .artist
        case .album: self = .album
        case .albumArtist: self = .albumArtist
        case .trackNumber, .totalTracks: self = .track
        case .discNumber, .totalDiscs: self = .disc
        case .year: self = .year
        case .genre: self = .genre
        case .composer: self = .composer
        case .comment: self = .comment
        case .grouping: self = .grouping
        case .bpm: self = .bpm
        case .copyright: self = .copyright
        case .publisher: self = .publisher
        case .encoder: self = .encoder
        case .isrc: self = .isrc
        case .sortTitle: self = .sortTitle
        case .sortArtist: self = .sortArtist
        case .sortAlbum: self = .sortAlbum
        case .sortAlbumArtist: self = .sortAlbumArtist
        }
    }

    init?(frameID: String) {
        switch frameID {
        case "TIT2": self = .title
        case "TPE1": self = .artist
        case "TALB": self = .album
        case "TPE2": self = .albumArtist
        case "TRCK": self = .track
        case "TPOS": self = .disc
        case "TYER", "TDRC": self = .year
        case "TCON": self = .genre
        case "TCOM": self = .composer
        case "COMM": self = .comment
        case "TIT1": self = .grouping
        case "TBPM": self = .bpm
        case "TCOP": self = .copyright
        case "TPUB": self = .publisher
        case "TSSE": self = .encoder
        case "TSRC": self = .isrc
        case "TSOT": self = .sortTitle
        case "TSOP": self = .sortArtist
        case "TSOA": self = .sortAlbum
        case "TSO2": self = .sortAlbumArtist
        case "APIC": self = .artwork
        default: return nil
        }
    }

    func frameID(version: Int) -> String {
        switch self {
        case .title: "TIT2"
        case .artist: "TPE1"
        case .album: "TALB"
        case .albumArtist: "TPE2"
        case .track: "TRCK"
        case .disc: "TPOS"
        case .year: version == 3 ? "TYER" : "TDRC"
        case .genre: "TCON"
        case .composer: "TCOM"
        case .comment: "COMM"
        case .grouping: "TIT1"
        case .bpm: "TBPM"
        case .copyright: "TCOP"
        case .publisher: "TPUB"
        case .encoder: "TSSE"
        case .isrc: "TSRC"
        case .sortTitle: "TSOT"
        case .sortArtist: "TSOP"
        case .sortAlbum: "TSOA"
        case .sortAlbumArtist: "TSO2"
        case .artwork: "APIC"
        }
    }
}

private struct RawID3Frame {
    let id: String
    let raw: Data
    let content: Data

    var isDefaultComment: Bool {
        guard id == "COMM", content.count >= 5 else { return false }
        switch content[0] {
        case 0, 3:
            return content[4] == 0
        case 1:
            guard content.count >= 8 else { return false }
            let hasBOM = (content[4] == 0xFF && content[5] == 0xFE)
                || (content[4] == 0xFE && content[5] == 0xFF)
            return hasBOM && content[6] == 0 && content[7] == 0
        case 2:
            return content.count >= 6 && content[4] == 0 && content[5] == 0
        default:
            return false
        }
    }
}

private struct ParsedID3Tag {
    let version: Int
    let headerFlags: UInt8
    let frames: [RawID3Frame]
    let audioStart: Int

    static func parse(_ data: Data) throws -> ParsedID3Tag {
        guard data.count >= 10, data.prefix(3) == Data("ID3".utf8) else {
            return ParsedID3Tag(version: 4, headerFlags: 0, frames: [], audioStart: 0)
        }

        let version = Int(data[3])
        guard version == 3 || version == 4 else {
            throw MetadataWriteError.unsupportedID3Version(version)
        }
        let flags = data[5]
        if flags & 0x80 != 0 { throw MetadataWriteError.unsupportedTagFeature("global unsynchronization") }
        if flags & 0x40 != 0 { throw MetadataWriteError.unsupportedTagFeature("an extended ID3 header") }
        if version == 4, flags & 0x10 != 0 { throw MetadataWriteError.unsupportedTagFeature("an ID3 footer") }

        let bodySize = try decodeSynchsafe(data[6..<10])
        let audioStart = 10 + bodySize
        guard audioStart <= data.count else { throw MetadataWriteError.malformedTag("declared size exceeds the file") }

        var frames: [RawID3Frame] = []
        var cursor = 10
        while cursor + 10 <= audioStart {
            let idBytes = data[cursor..<(cursor + 4)]
            if idBytes.allSatisfy({ $0 == 0 }) { break }
            guard idBytes.allSatisfy({ (0x41...0x5A).contains($0) || (0x30...0x39).contains($0) }),
                  let id = String(data: idBytes, encoding: .isoLatin1) else {
                throw MetadataWriteError.malformedTag("invalid frame identifier")
            }

            let frameSize: Int
            if version == 4 {
                frameSize = try decodeSynchsafe(data[(cursor + 4)..<(cursor + 8)])
            } else {
                frameSize = Int(data[cursor + 4]) << 24
                    | Int(data[cursor + 5]) << 16
                    | Int(data[cursor + 6]) << 8
                    | Int(data[cursor + 7])
            }
            guard frameSize > 0, cursor + 10 + frameSize <= audioStart else {
                throw MetadataWriteError.malformedTag("invalid size for frame \(id)")
            }

            let end = cursor + 10 + frameSize
            frames.append(RawID3Frame(
                id: id,
                raw: data.subdata(in: cursor..<end),
                content: data.subdata(in: (cursor + 10)..<end)
            ))
            cursor = end
        }

        return ParsedID3Tag(version: version, headerFlags: flags, frames: frames, audioStart: audioStart)
    }

    private static func decodeSynchsafe(_ bytes: Data.SubSequence) throws -> Int {
        guard bytes.count == 4, bytes.allSatisfy({ $0 & 0x80 == 0 }) else {
            throw MetadataWriteError.malformedTag("invalid synchsafe size")
        }
        return bytes.reduce(0) { ($0 << 7) | Int($1) }
    }
}
