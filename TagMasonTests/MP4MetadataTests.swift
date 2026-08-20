import Foundation
import TagLibSwift
import Testing
@testable import TagMasonCore

@Suite("MP4 metadata")
struct MP4MetadataTests {
    @Test("A real H.264/AAC music video is read with common tags and media properties")
    func readsRealMusicVideo() async throws {
        let file = try FixtureMP4.copyToTemporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }

        let metadata = try await MP4MetadataProvider().readMetadata(from: file)

        #expect(metadata.title == "Original Video")
        #expect(metadata.artist == "Fixture Artist")
        #expect(metadata.album == "Fixture Album")
        #expect(metadata.genre == "Pop")
        #expect(metadata.year == 2024)
        #expect(metadata.trackNumber == 2)
        #expect(metadata.totalTracks == 9)
        #expect(metadata.discNumber == 1)
        #expect(metadata.totalDiscs == 2)
        #expect(metadata.duration != nil)
        #expect(metadata.bitrate != nil)
        #expect(metadata.sampleRate == 44_100)
        #expect(metadata.channelCount == 1)
        #expect(metadata.codec == "MP4 Video")
    }

    @Test("All editable MP4 fields and artwork round-trip without changing encoded media")
    func roundTripsAllFieldsAndPreservesMedia() async throws {
        let fileURL = try FixtureMP4.copyToTemporaryFile()
        defer { try? FileManager.default.removeItem(at: fileURL) }

        guard let tagFile = TagLibSwift.AudioFile(path: fileURL.path) else {
            Issue.record("TagLib could not open the fixture")
            return
        }
        var originalProperties = tagFile.properties
        originalProperties["TAGMASON_SENTINEL"] = ["preserve me 🧱"]
        #expect(tagFile.setProperties(originalProperties).isEmpty)
        try tagFile.save()

        let before = try MP4ContainerInspector.inspect(fileURL)
        var metadata = try MP4MetadataProvider.readTagLibMetadata(from: fileURL)
        let expected: [(MetadataField, String)] = [
            (.title, "Été 夜 🎬"), (.artist, "New Artist"), (.album, "New Album"),
            (.albumArtist, "Various Artists"), (.trackNumber, "7"), (.totalTracks, "12"),
            (.discNumber, "2"), (.totalDiscs, "3"), (.year, "2026"), (.genre, "Synthwave"),
            (.composer, "A. Composer"), (.comment, "Updated safely"), (.grouping, "Music Videos"),
            (.bpm, "128"), (.copyright, "© 2026 Example"), (.publisher, "Example Label"),
            (.encoder, "TagMason Test"), (.isrc, "USAAA2600001"),
            (.sortTitle, "Ete"), (.sortArtist, "Artist, New"),
            (.sortAlbum, "Album, New"), (.sortAlbumArtist, "Artists, Various")
        ]
        var changes = PendingChanges()
        for (field, value) in expected {
            metadata.apply(.set(value), to: field)
            changes.set(.set(value), for: field)
        }
        let artwork = try EmbeddedArtwork.imported(from: FixtureMP4.onePixelPNG)
        metadata.artworks = [artwork]
        changes.setArtwork(.replace(artwork))

        try SafeMP4MetadataWriter.writeSynchronously(
            metadata: metadata,
            changes: changes,
            to: fileURL
        )

        let after = try MP4ContainerInspector.inspect(fileURL)
        #expect(after.mediaPayloads == before.mediaPayloads)
        let reread = try await MP4MetadataProvider().readMetadata(from: fileURL)
        for (field, value) in expected {
            #expect(reread.value(for: field) == value)
        }
        #expect(reread.primaryArtwork?.data == artwork.data)

        guard let reopened = TagLibSwift.AudioFile(path: fileURL.path) else {
            Issue.record("Saved fixture could not be reopened")
            return
        }
        #expect(reopened.properties["TAGMASON_SENTINEL"] == ["preserve me 🧱"])
    }

    @Test("Explicit MP4 tag and artwork removal preserves the video and audio payload")
    func removesTagsAndArtwork() async throws {
        let fileURL = try FixtureMP4.copyToTemporaryFile()
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let before = try MP4ContainerInspector.inspect(fileURL)
        var metadata = try MP4MetadataProvider.readTagLibMetadata(from: fileURL)
        metadata.title = ""
        metadata.artworks = []
        var changes = PendingChanges()
        changes.set(.remove, for: .title)
        changes.setArtwork(.remove)

        try SafeMP4MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: fileURL)

        let after = try MP4ContainerInspector.inspect(fileURL)
        #expect(after.mediaPayloads == before.mediaPayloads)
        let reread = try await MP4MetadataProvider().readMetadata(from: fileURL)
        #expect(reread.title.isEmpty)
        #expect(reread.artworks.isEmpty)
    }

    @Test("Malformed and fragmented containers are rejected without touching the source")
    func rejectsUnsafeContainers() throws {
        let malformed = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        let malformedBytes = Data([0, 0, 0, 100]) + Data("ftyp".utf8) + Data([1, 2, 3])
        try malformedBytes.write(to: malformed)
        defer { try? FileManager.default.removeItem(at: malformed) }

        var metadata = AudioMetadata.empty
        metadata.title = "Never written"
        var changes = PendingChanges()
        changes.set(.set("Never written"), for: .title)
        #expect(throws: MetadataWriteError.self) {
            try SafeMP4MetadataWriter.writeSynchronously(
                metadata: metadata,
                changes: changes,
                to: malformed
            )
        }
        #expect(try Data(contentsOf: malformed) == malformedBytes)

        let fragmented = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        let fragmentedBytes = FixtureMP4.box("ftyp") + FixtureMP4.box("moov")
            + FixtureMP4.box("moof") + FixtureMP4.box("mdat", payload: Data([1, 2, 3]))
        try fragmentedBytes.write(to: fragmented)
        defer { try? FileManager.default.removeItem(at: fragmented) }
        #expect(throws: MetadataWriteError.unsupportedMP4Feature("fragmented-movie boxes (moof)")) {
            try SafeMP4MetadataWriter.writeSynchronously(
                metadata: metadata,
                changes: changes,
                to: fragmented
            )
        }
        #expect(try Data(contentsOf: fragmented) == fragmentedBytes)
    }

    @Test("The container inspector handles 64-bit box sizes")
    func handlesExtendedAtomSizes() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        var extendedMdat = Data([0, 0, 0, 1]) + Data("mdat".utf8)
        var size = UInt64(20).bigEndian
        withUnsafeBytes(of: &size) { extendedMdat.append(contentsOf: $0) }
        extendedMdat.append(Data([0xDE, 0xAD, 0xBE, 0xEF]))
        let data = FixtureMP4.box("ftyp") + FixtureMP4.box("moov") + extendedMdat
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let inspection = try MP4ContainerInspector.inspect(url)
        #expect(inspection.mediaPayloads.count == 1)
        #expect(inspection.mediaPayloads[0].byteCount == 4)
    }

    @Test("Media routing rejects unrelated extensions and supports MP4 renames")
    func routesAndRenamesMP4() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: directory.appendingPathComponent("audio.mp3"))
        try Data().write(to: directory.appendingPathComponent("video.mp4"))
        try Data().write(to: directory.appendingPathComponent("notes.txt"))

        let discovered = await MP3DiscoveryService().discoverMediaFiles(at: [directory])
        #expect(Set(discovered.map(\.lastPathComponent)) == ["audio.mp3", "video.mp4"])

        var metadata = AudioMetadata.empty
        metadata.title = "Renamed Video"
        let video = AudioFile(url: directory.appendingPathComponent("video.mp4"), metadata: metadata)
        let preview = try FilenameTemplateEngine.plan(files: [video], template: "%title%")
        #expect(preview[0].issue == nil)
        #expect(preview[0].operation.destination.lastPathComponent == "Renamed Video.mp4")

        let wrongExtension = FileRenamePlanner.preview([
            FileRenameOperation(
                source: directory.appendingPathComponent("video.mp4"),
                destination: directory.appendingPathComponent("video.mp3")
            )
        ])
        #expect(wrongExtension[0].issue != nil)
    }
}

private final class FixtureBundleToken {}

private enum FixtureMP4 {
    static func copyToTemporaryFile() throws -> URL {
        guard let source = Bundle(for: FixtureBundleToken.self)
            .url(forResource: "music-video", withExtension: "mp4") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    static func box(_ type: String, payload: Data = Data()) -> Data {
        var result = Data()
        var size = UInt32(8 + payload.count).bigEndian
        withUnsafeBytes(of: &size) { result.append(contentsOf: $0) }
        result.append(Data(type.utf8))
        result.append(payload)
        return result
    }

    static let onePixelPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M/wHwAE/wJ/l7y9WQAAAABJRU5ErkJggg=="
    )!
}
