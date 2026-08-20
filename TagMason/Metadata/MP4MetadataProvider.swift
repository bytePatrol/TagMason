@preconcurrency import AVFoundation
import Foundation
import OSLog
import TagLibSwift

public struct MP4MetadataProvider: AudioMetadataProviding {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "TagMason",
        category: "MP4Metadata"
    )

    public init() {}

    public func readMetadata(from url: URL) async throws -> AudioMetadata {
        guard SupportedMediaFormat(url: url) == .mp4 else {
            throw AudioMetadataError.unsupportedFile(url)
        }

        var metadata = try await Task.detached(priority: .utility) {
            try Self.readTagLibMetadata(from: url)
        }.value

        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration).seconds,
           duration.isFinite, duration > 0 {
            metadata.duration = duration
        }

        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        metadata.codec = videoTracks.isEmpty ? "MP4 Audio" : "MP4 Video"

        if metadata.bitrate == nil,
           let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
           let rate = try? await audioTrack.load(.estimatedDataRate), rate > 0 {
            metadata.bitrate = Int((Double(rate) / 1_000).rounded())
        }

        Self.logger.debug("Read MP4 metadata for a file")
        return metadata
    }

    static func readTagLibMetadata(from url: URL) throws -> AudioMetadata {
        guard let file = TagLibSwift.AudioFile(path: url.path), file.isValid else {
            throw AudioMetadataError.unreadableMetadata(url)
        }

        let properties = file.properties
        var metadata = AudioMetadata.empty
        metadata.title = first("TITLE", in: properties)
        metadata.artist = first("ARTIST", in: properties)
        metadata.album = first("ALBUM", in: properties)
        metadata.albumArtist = first("ALBUMARTIST", in: properties)
        (metadata.trackNumber, metadata.totalTracks) = partAndTotal(first("TRACKNUMBER", in: properties))
        (metadata.discNumber, metadata.totalDiscs) = partAndTotal(first("DISCNUMBER", in: properties))
        metadata.year = leadingNumber(first("DATE", in: properties), maximumDigits: 4)
        metadata.genre = first("GENRE", in: properties)
        metadata.composer = first("COMPOSER", in: properties)
        metadata.comment = first("COMMENT", in: properties)
        metadata.grouping = first("GROUPING", in: properties)
        metadata.bpm = Int(first("BPM", in: properties))
        metadata.copyright = first("COPYRIGHT", in: properties)
        metadata.publisher = first("LABEL", in: properties)
        metadata.encoder = first("ENCODING", in: properties, fallback: "ENCODEDBY")
        metadata.isrc = first("ISRC", in: properties)
        metadata.sortTitle = first("TITLESORT", in: properties)
        metadata.sortArtist = first("ARTISTSORT", in: properties)
        metadata.sortAlbum = first("ALBUMSORT", in: properties)
        metadata.sortAlbumArtist = first("ALBUMARTISTSORT", in: properties)

        metadata.artworks = file.pictures.compactMap { picture in
            let format: ArtworkFormat
            switch picture.mimeType.lowercased() {
            case "image/jpeg", "image/jpg": format = .jpeg
            case "image/png": format = .png
            default: return nil
            }
            return EmbeddedArtwork(data: picture.data, format: format, pictureType: 0x03)
        }

        if let audio = file.audioProperties {
            if audio.lengthInMilliseconds > 0 {
                metadata.duration = Double(audio.lengthInMilliseconds) / 1_000
            }
            if audio.bitrate > 0 { metadata.bitrate = audio.bitrate }
            if audio.sampleRate > 0 { metadata.sampleRate = Double(audio.sampleRate) }
            if audio.channels > 0 { metadata.channelCount = audio.channels }
        }

        let resources = try? url.resourceValues(forKeys: [
            .fileSizeKey, .creationDateKey, .contentModificationDateKey
        ])
        metadata.fileSize = resources?.fileSize.map(Int64.init)
        metadata.creationDate = resources?.creationDate
        metadata.modificationDate = resources?.contentModificationDate
        metadata.codec = "MP4"
        return metadata
    }

    private static func first(
        _ key: String,
        in properties: TagLibSwift.PropertyMap,
        fallback: String? = nil
    ) -> String {
        if let value = properties[key]?.first { return value }
        if let fallback, let value = properties[fallback]?.first { return value }
        return ""
    }

    private static func partAndTotal(_ value: String) -> (Int?, Int?) {
        let pieces = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        return (pieces.first.flatMap { Int($0) }, pieces.count > 1 ? Int(pieces[1]) : nil)
    }

    private static func leadingNumber(_ value: String, maximumDigits: Int) -> Int? {
        let digits = value.prefix(maximumDigits).prefix(while: \.isNumber)
        return digits.isEmpty ? nil : Int(digits)
    }
}
