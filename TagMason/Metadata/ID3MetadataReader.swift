import Foundation
import ID3TagEditor
import OSLog

/// Synchronous, read-only ID3 adapter. Call it away from the main actor.
public struct ID3MetadataReader: Sendable {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TagMason", category: "Metadata")

    public init() {}

    public func read(from url: URL) throws -> AudioMetadata {
        guard url.pathExtension.lowercased() == "mp3" else {
            throw AudioMetadataError.unsupportedFile(url)
        }

        var metadata = AudioMetadata.empty
        let resourceValues = try? url.resourceValues(forKeys: [
            .fileSizeKey, .creationDateKey, .contentModificationDateKey
        ])
        metadata.fileSize = resourceValues?.fileSize.map(Int64.init)
        metadata.creationDate = resourceValues?.creationDate
        metadata.modificationDate = resourceValues?.contentModificationDate

        guard let tag = try ID3TagEditor().read(from: url.path) else {
            return metadata
        }

        let reader = ID3TagContentReader(id3Tag: tag)
        metadata.title = reader.title() ?? ""
        metadata.artist = reader.artist() ?? ""
        metadata.album = reader.album() ?? ""
        metadata.albumArtist = reader.albumArtist() ?? ""
        metadata.trackNumber = reader.trackPosition()?.position
        metadata.totalTracks = reader.trackPosition()?.total
        metadata.discNumber = reader.discPosition()?.position
        metadata.totalDiscs = reader.discPosition()?.total
        metadata.year = reader.recordingDateTime()?.year ?? reader.recordingYear()
        metadata.composer = reader.composer() ?? ""
        metadata.comment = reader.comments().first?.content ?? ""
        metadata.artworks = reader.attachedPictures().map { picture in
            EmbeddedArtwork(
                data: picture.picture,
                format: picture.format == .png ? .png : .jpeg,
                pictureType: picture.type.rawValue
            )
        }

        if let genre = reader.genre() {
            metadata.genre = genre.description
                ?? genre.identifier.map { String(describing: $0).capitalized }
                ?? ""
        }

        let supplemental = ID3SupplementalTextReader.read(from: url)
        metadata.grouping = supplemental["TIT1"] ?? ""
        metadata.bpm = supplemental["TBPM"].flatMap(Int.init)
        metadata.copyright = supplemental["TCOP"] ?? ""
        metadata.publisher = supplemental["TPUB"] ?? ""
        metadata.encoder = supplemental["TSSE"] ?? ""
        metadata.isrc = supplemental["TSRC"] ?? ""
        metadata.sortTitle = supplemental["TSOT"] ?? ""
        metadata.sortArtist = supplemental["TSOP"] ?? ""
        metadata.sortAlbum = supplemental["TSOA"] ?? ""
        metadata.sortAlbumArtist = supplemental["TSO2"] ?? ""

        Self.logger.debug("Read ID3 metadata for a file")
        return metadata
    }
}
