import CryptoKit
import Foundation
import OSLog
import TagLibSwift

/// Writes MP4/iTunes metadata on a sibling copy, proves every `mdat` payload is
/// byte-identical, validates requested values by reopening the result, and only
/// then atomically replaces the source file.
public struct SafeMP4MetadataWriter: AudioMetadataWriting {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "TagMason",
        category: "MP4Writing"
    )

    public init() {}

    public func write(metadata: AudioMetadata, changes: PendingChanges, to url: URL) async throws {
        try await Task.detached(priority: .utility) {
            try Self.writeSynchronously(metadata: metadata, changes: changes, to: url)
        }.value
    }

    static func writeSynchronously(
        metadata: AudioMetadata,
        changes: PendingChanges,
        to url: URL
    ) throws {
        guard SupportedMediaFormat(url: url) == .mp4 else { throw MetadataWriteError.unsupportedFile }
        guard FileManager.default.fileExists(atPath: url.path) else { throw MetadataWriteError.sourceMissing }
        guard FileManager.default.isWritableFile(atPath: url.path) else { throw MetadataWriteError.permissionDenied }
        guard !changes.isEmpty else { return }

        try validateRanges(metadata: metadata, changes: changes)
        let originalStructure = try MP4ContainerInspector.inspect(url)
        guard !originalStructure.containsFragmentedMovie else {
            throw MetadataWriteError.unsupportedMP4Feature("fragmented-movie boxes (moof)")
        }

        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent(".tagmason-\(UUID().uuidString).tmp.mp4")

        do {
            try FileManager.default.copyItem(at: url, to: temporaryURL)
            try apply(metadata: metadata, changes: changes, to: temporaryURL)

            let updatedStructure = try MP4ContainerInspector.inspect(temporaryURL)
            guard !updatedStructure.containsFragmentedMovie else {
                throw MetadataWriteError.validationFailed("the result unexpectedly became fragmented")
            }
            guard originalStructure.mediaPayloads == updatedStructure.mediaPayloads else {
                throw MetadataWriteError.mediaPayloadChanged
            }

            try validate(metadata: metadata, changes: changes, at: temporaryURL)
            do {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporaryURL)
            } catch {
                throw MetadataWriteError.replacementFailed(error.localizedDescription)
            }
            Self.logger.info("Safely wrote metadata to one MP4 file")
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    private static func apply(
        metadata: AudioMetadata,
        changes: PendingChanges,
        to url: URL
    ) throws {
        guard let file = TagLibSwift.AudioFile(path: url.path), file.isValid else {
            throw MetadataWriteError.invalidMP4("TagLib could not parse the copied file")
        }

        var properties = file.properties
        let groups = Set(changes.touchedFields.map(MP4PropertyGroup.init))
        for group in groups {
            set(group.value(from: metadata), for: group.propertyKey, in: &properties)
        }

        let rejected = file.setProperties(properties)
        let rejectedTouched = rejected.filter { groups.map(\.propertyKey).contains($0.key) }
        guard rejectedTouched.isEmpty else {
            throw MetadataWriteError.unsupportedTagFeature(
                rejectedTouched.keys.sorted().joined(separator: ", ")
            )
        }

        if changes.artworkEdit != nil {
            let pictures = metadata.artworks.map {
                TagLibSwift.Picture(data: $0.data, mimeType: $0.format.mimeType, pictureType: .frontCover)
            }
            guard file.setPictures(pictures) else {
                throw MetadataWriteError.unsupportedTagFeature("embedded artwork")
            }
        }

        do {
            try file.save()
        } catch {
            throw MetadataWriteError.validationFailed("TagLib could not save the copied file")
        }
    }

    private static func validate(
        metadata: AudioMetadata,
        changes: PendingChanges,
        at url: URL
    ) throws {
        guard let file = TagLibSwift.AudioFile(path: url.path), file.isValid else {
            throw MetadataWriteError.validationFailed("the saved MP4 cannot be reopened")
        }
        let properties = file.properties
        let groups = Set(changes.touchedFields.map(MP4PropertyGroup.init))
        for group in groups {
            let actual = properties[group.propertyKey]?.first ?? ""
            let expected = group.value(from: metadata) ?? ""
            guard actual == expected else {
                throw MetadataWriteError.validationFailed(
                    "\(group.propertyKey) read back as \(actual.debugDescription), expected \(expected.debugDescription)"
                )
            }
        }

        if changes.artworkEdit != nil {
            let expected = metadata.artworks.map(\.data)
            let actual = file.pictures.map(\.data)
            guard actual == expected else {
                throw MetadataWriteError.validationFailed("embedded artwork did not round-trip")
            }
        }
    }

    private static func set(
        _ value: String?,
        for key: String,
        in properties: inout TagLibSwift.PropertyMap
    ) {
        if let value, !value.isEmpty {
            properties[key] = [value]
        } else {
            properties.removeValue(forKey: key)
        }
    }

    private static func validateRanges(metadata: AudioMetadata, changes: PendingChanges) throws {
        if changes.touchedFields.contains(.year),
           let year = metadata.year, !(1...9_999).contains(year) {
            throw MetadataWriteError.valueOutOfRange("Year")
        }
        if changes.touchedFields.contains(.bpm),
           let bpm = metadata.bpm, !(1...999).contains(bpm) {
            throw MetadataWriteError.valueOutOfRange("BPM")
        }
        if !changes.touchedFields.isDisjoint(with: [.trackNumber, .totalTracks]),
           metadata.trackNumber == nil, metadata.totalTracks != nil {
            throw MetadataWriteError.valueOutOfRange("Total Tracks (a track number is required)")
        }
        if !changes.touchedFields.isDisjoint(with: [.discNumber, .totalDiscs]),
           metadata.discNumber == nil, metadata.totalDiscs != nil {
            throw MetadataWriteError.valueOutOfRange("Total Discs (a disc number is required)")
        }
    }
}

private enum MP4PropertyGroup: Hashable {
    case title, artist, album, albumArtist, track, disc, year, genre, composer, comment
    case grouping, bpm, copyright, publisher, encoder, isrc
    case sortTitle, sortArtist, sortAlbum, sortAlbumArtist

    init(_ field: MetadataField) {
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

    var propertyKey: String {
        switch self {
        case .title: "TITLE"
        case .artist: "ARTIST"
        case .album: "ALBUM"
        case .albumArtist: "ALBUMARTIST"
        case .track: "TRACKNUMBER"
        case .disc: "DISCNUMBER"
        case .year: "DATE"
        case .genre: "GENRE"
        case .composer: "COMPOSER"
        case .comment: "COMMENT"
        case .grouping: "GROUPING"
        case .bpm: "BPM"
        case .copyright: "COPYRIGHT"
        case .publisher: "LABEL"
        case .encoder: "ENCODING"
        case .isrc: "ISRC"
        case .sortTitle: "TITLESORT"
        case .sortArtist: "ARTISTSORT"
        case .sortAlbum: "ALBUMSORT"
        case .sortAlbumArtist: "ALBUMARTISTSORT"
        }
    }

    func value(from metadata: AudioMetadata) -> String? {
        func nonempty(_ value: String) -> String? { value.isEmpty ? nil : value }
        func partOfTotal(_ part: Int?, _ total: Int?) -> String? {
            guard let part else { return nil }
            return total.map { "\(part)/\($0)" } ?? String(part)
        }
        switch self {
        case .title: return nonempty(metadata.title)
        case .artist: return nonempty(metadata.artist)
        case .album: return nonempty(metadata.album)
        case .albumArtist: return nonempty(metadata.albumArtist)
        case .track: return partOfTotal(metadata.trackNumber, metadata.totalTracks)
        case .disc: return partOfTotal(metadata.discNumber, metadata.totalDiscs)
        case .year: return metadata.year.map(String.init)
        case .genre: return nonempty(metadata.genre)
        case .composer: return nonempty(metadata.composer)
        case .comment: return nonempty(metadata.comment)
        case .grouping: return nonempty(metadata.grouping)
        case .bpm: return metadata.bpm.map(String.init)
        case .copyright: return nonempty(metadata.copyright)
        case .publisher: return nonempty(metadata.publisher)
        case .encoder: return nonempty(metadata.encoder)
        case .isrc: return nonempty(metadata.isrc)
        case .sortTitle: return nonempty(metadata.sortTitle)
        case .sortArtist: return nonempty(metadata.sortArtist)
        case .sortAlbum: return nonempty(metadata.sortAlbum)
        case .sortAlbumArtist: return nonempty(metadata.sortAlbumArtist)
        }
    }
}

struct MP4ContainerInspection: Sendable, Equatable {
    struct MediaPayload: Sendable, Equatable {
        let byteCount: UInt64
        let sha256: String
    }

    let mediaPayloads: [MediaPayload]
    let containsFragmentedMovie: Bool
}

enum MP4ContainerInspector {
    static func inspect(_ url: URL) throws -> MP4ContainerInspection {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let number = attributes[.size] as? NSNumber else {
            throw MetadataWriteError.invalidMP4("file size is unavailable")
        }
        let fileSize = number.uint64Value
        guard fileSize >= 8 else { throw MetadataWriteError.invalidMP4("file is too small") }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var offset: UInt64 = 0
        var types: [String] = []
        var mediaPayloads: [MP4ContainerInspection.MediaPayload] = []

        while offset < fileSize {
            try handle.seek(toOffset: offset)
            let header = try readExactly(handle, count: 8)
            let size32 = uint32(header, at: 0)
            let type = String(decoding: header[4..<8], as: Unicode.ASCII.self)
            var headerSize: UInt64 = 8
            let atomSize: UInt64
            if size32 == 1 {
                let extended = try readExactly(handle, count: 8)
                atomSize = uint64(extended, at: 0)
                headerSize = 16
            } else if size32 == 0 {
                atomSize = fileSize - offset
            } else {
                atomSize = UInt64(size32)
            }

            guard atomSize >= headerSize else {
                throw MetadataWriteError.invalidMP4("\(type) has an invalid size")
            }
            let (end, overflow) = offset.addingReportingOverflow(atomSize)
            guard !overflow, end <= fileSize else {
                throw MetadataWriteError.invalidMP4("\(type) extends beyond the end of the file")
            }
            types.append(type)

            if type == "mdat" {
                let payloadSize = atomSize - headerSize
                let digest = try hash(handle, byteCount: payloadSize)
                mediaPayloads.append(.init(byteCount: payloadSize, sha256: digest))
            }
            offset = end
        }

        guard offset == fileSize else { throw MetadataWriteError.invalidMP4("atom boundaries do not reach EOF") }
        guard types.contains("ftyp") else { throw MetadataWriteError.invalidMP4("missing ftyp box") }
        guard types.contains("moov") else { throw MetadataWriteError.invalidMP4("missing moov box") }
        guard !mediaPayloads.isEmpty else { throw MetadataWriteError.invalidMP4("missing mdat box") }
        return MP4ContainerInspection(
            mediaPayloads: mediaPayloads,
            containsFragmentedMovie: types.contains("moof")
        )
    }

    private static func hash(_ handle: FileHandle, byteCount: UInt64) throws -> String {
        var remaining = byteCount
        var hasher = SHA256()
        while remaining > 0 {
            let request = Int(min(remaining, 1_048_576))
            let data = try readExactly(handle, count: request)
            hasher.update(data: data)
            remaining -= UInt64(data.count)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func readExactly(_ handle: FileHandle, count: Int) throws -> Data {
        var data = Data()
        data.reserveCapacity(count)
        while data.count < count {
            let chunk = try handle.read(upToCount: count - data.count) ?? Data()
            guard !chunk.isEmpty else {
                throw MetadataWriteError.invalidMP4("unexpected end of file")
            }
            data.append(chunk)
        }
        return data
    }

    private static func uint32(_ data: Data, at offset: Int) -> UInt32 {
        data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private static func uint64(_ data: Data, at offset: Int) -> UInt64 {
        data[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
