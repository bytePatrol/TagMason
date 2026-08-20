import AppKit
import Foundation
import Testing
@testable import TagMasonCore

struct ID3MetadataReaderTests {
    private let reader = ID3MetadataReader()

    @Test("Reads ID3v2.3 fields and Unicode")
    func readsID3v23() throws {
        let file = try FixtureMP3.make(
            version: .v23,
            frames: [
                ("TIT2", "Café del Mar ☀️"),
                ("TPE1", "Beyoncé"),
                ("TALB", "Sueño"),
                ("TRCK", "3/12"),
                ("TYER", "1999"),
                ("TCON", "Electronic")
            ]
        )
        defer { try? FileManager.default.removeItem(at: file) }

        let metadata = try reader.read(from: file)

        #expect(metadata.title == "Café del Mar ☀️")
        #expect(metadata.artist == "Beyoncé")
        #expect(metadata.album == "Sueño")
        #expect(metadata.trackNumber == 3)
        #expect(metadata.totalTracks == 12)
        #expect(metadata.year == 1999)
        #expect(metadata.genre == "Electronic")
    }

    @Test("Reads ID3v2.4 UTF-8 fields and recording date")
    func readsID3v24() throws {
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [
                ("TIT2", "東京の夜 🎧"),
                ("TPE1", "宇多田ヒカル"),
                ("TALB", "Unicode Album"),
                ("TRCK", "07/09"),
                ("TDRC", "2024"),
                ("TCON", "Pop")
            ]
        )
        defer { try? FileManager.default.removeItem(at: file) }

        let metadata = try reader.read(from: file)

        #expect(metadata.title == "東京の夜 🎧")
        #expect(metadata.artist == "宇多田ヒカル")
        #expect(metadata.trackNumber == 7)
        #expect(metadata.totalTracks == 9)
        #expect(metadata.year == 2024)
        #expect(metadata.genre == "Pop")
    }

    @Test("Reads the complete supplemental ID3 text field set")
    func readsSupplementalFields() throws {
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [
                ("TIT2", "Title"), ("TIT1", "Movement"), ("TBPM", "128"),
                ("TCOP", "© 2026 Artist"), ("TPUB", "Label"), ("TSSE", "Encoder 1"),
                ("TSRC", "USRC17607839"), ("TSOT", "Title, The"),
                ("TSOP", "Artist, The"), ("TSOA", "Album, The"), ("TSO2", "Various")
            ]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let metadata = try reader.read(from: file)
        #expect(metadata.grouping == "Movement")
        #expect(metadata.bpm == 128)
        #expect(metadata.publisher == "Label")
        #expect(metadata.encoder == "Encoder 1")
        #expect(metadata.isrc == "USRC17607839")
        #expect(metadata.sortTitle == "Title, The")
        #expect(metadata.sortAlbumArtist == "Various")
    }

    @Test("An untagged MP3 returns empty metadata without failing")
    func readsUntaggedFile() throws {
        let file = try FixtureMP3.makeUntagged()
        defer { try? FileManager.default.removeItem(at: file) }

        let metadata = try reader.read(from: file)

        #expect(metadata.title.isEmpty)
        #expect(metadata.artist.isEmpty)
        #expect(metadata.trackNumber == nil)
        #expect(metadata.year == nil)
    }

    @Test("Rejects unsupported file extensions")
    func rejectsUnsupportedExtension() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        #expect(throws: AudioMetadataError.self) {
            _ = try reader.read(from: file)
        }
    }

    @Test("Reads multiple embedded images and their dimensions")
    func readsArtwork() throws {
        let png = try FixtureMP3.onePixelPNG()
        let jpeg = try FixtureMP3.onePixelJPEG()
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [("TIT2", "With Covers")],
            rawFrames: [
                FixtureMP3.artworkFrame(data: png, format: .png, type: 0x03, version: .v24),
                FixtureMP3.artworkFrame(data: jpeg, format: .jpeg, type: 0x04, version: .v24)
            ]
        )
        defer { try? FileManager.default.removeItem(at: file) }

        let metadata = try reader.read(from: file)

        #expect(metadata.artworks.count == 2)
        #expect(metadata.primaryArtwork?.data == png)
        #expect(metadata.primaryArtwork?.format == .png)
        #expect(metadata.primaryArtwork?.pixelWidth == 1)
        #expect(metadata.primaryArtwork?.pixelHeight == 1)
    }
}

struct SafeMP3MetadataWriterTests {
    private let reader = ID3MetadataReader()

    @Test("ID3v2.3 edits round-trip without changing audio")
    func writesV23AndPreservesAudio() throws {
        let file = try FixtureMP3.make(
            version: .v23,
            frames: [
                ("TIT2", "Original"), ("TPE1", "Artist"), ("TALB", "Album"),
                ("TRCK", "1/8"), ("TYER", "2001"), ("TCON", "Rock")
            ]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)

        var metadata = try reader.read(from: file)
        var changes = PendingChanges()
        for (field, value) in [
            (MetadataField.title, "Nouvelle chanson 🎸"),
            (.trackNumber, "3"), (.totalTracks, "10"), (.year, "2026"),
            (.composer, "Zoë Composer"), (.comment, "Edited safely")
        ] {
            let edit = MetadataEdit.set(value)
            metadata.apply(edit, to: field)
            changes.set(edit, for: field)
        }

        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)

        let after = try Data(contentsOf: file)
        let reread = try reader.read(from: file)
        #expect(reread.title == "Nouvelle chanson 🎸")
        #expect(reread.trackNumber == 3)
        #expect(reread.totalTracks == 10)
        #expect(reread.year == 2026)
        #expect(reread.composer == "Zoë Composer")
        #expect(reread.comment == "Edited safely")
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("ID3v2.4 preserves unknown and artwork frames verbatim")
    func preservesUnknownFramesAndArtwork() throws {
        let unknown = FixtureMP3.rawFrame(id: "XABC", content: Data([0xDE, 0xAD, 0xBE, 0xEF]), version: .v24)
        let artworkContent = Data([3])
            + Data("image/png".utf8) + Data([0, 3, 0])
            + Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let artwork = FixtureMP3.rawFrame(id: "APIC", content: artworkContent, version: .v24)
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [("TIT2", "Before"), ("TPE1", "Artist")],
            rawFrames: [unknown, artwork]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)

        var metadata = try reader.read(from: file)
        metadata.albumArtist = "Various Artists"
        metadata.title = "After"
        var changes = PendingChanges()
        changes.set(.set("Various Artists"), for: .albumArtist)
        changes.set(.set("After"), for: .title)

        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)

        let after = try Data(contentsOf: file)
        let reread = try reader.read(from: file)
        #expect(reread.title == "After")
        #expect(reread.albumArtist == "Various Artists")
        #expect(after.range(of: unknown) != nil)
        #expect(after.range(of: artwork) != nil)
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("Supplemental fields round-trip while preserving audio and unknown frames")
    func writesSupplementalFields() throws {
        let unknown = FixtureMP3.rawFrame(id: "XZZZ", content: Data([1, 2, 3]), version: .v24)
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [("TIT2", "Title"), ("TBPM", "100")],
            rawFrames: [unknown]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)
        var metadata = try reader.read(from: file)
        var changes = PendingChanges()
        let edits: [(MetadataField, String)] = [
            (.grouping, "Suite"), (.bpm, "124"), (.publisher, "Independent"),
            (.isrc, "GBAYE6800011"), (.sortArtist, "Artist, The"),
            (.sortAlbumArtist, "Collective, The")
        ]
        for (field, value) in edits {
            metadata.apply(.set(value), to: field)
            changes.set(.set(value), for: field)
        }
        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)
        let after = try Data(contentsOf: file)
        let reread = try reader.read(from: file)
        #expect(reread.grouping == "Suite")
        #expect(reread.bpm == 124)
        #expect(reread.publisher == "Independent")
        #expect(reread.isrc == "GBAYE6800011")
        #expect(reread.sortArtist == "Artist, The")
        #expect(after.range(of: unknown) != nil)
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("Writing an untagged MP3 creates a validated ID3v2.4 tag without changing audio")
    func writesUntaggedFile() throws {
        let file = try FixtureMP3.makeUntagged()
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)
        var metadata = AudioMetadata.empty
        metadata.title = "New Title"
        var changes = PendingChanges()
        changes.set(.set("New Title"), for: .title)
        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)
        let after = try Data(contentsOf: file)
        #expect(try reader.read(from: file).title == "New Title")
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("Explicit removal deletes only the requested field")
    func removesOnlyTouchedField() throws {
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [("TIT2", "Title"), ("TPE1", "Artist"), ("TALB", "Album")]
        )
        defer { try? FileManager.default.removeItem(at: file) }

        var metadata = try reader.read(from: file)
        metadata.apply(.remove, to: .artist)
        var changes = PendingChanges()
        changes.set(.remove, for: .artist)
        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)

        let reread = try reader.read(from: file)
        #expect(reread.title == "Title")
        #expect(reread.artist.isEmpty)
        #expect(reread.album == "Album")
    }

    @Test("Unsafe global unsynchronization is rejected without touching the file")
    func rejectsGlobalUnsynchronization() throws {
        let file = try FixtureMP3.make(version: .v23, frames: [("TIT2", "Original")])
        defer { try? FileManager.default.removeItem(at: file) }
        var bytes = try Data(contentsOf: file)
        bytes[5] = 0x80
        try bytes.write(to: file, options: .atomic)
        let before = try Data(contentsOf: file)

        var metadata = AudioMetadata.empty
        metadata.title = "Changed"
        var changes = PendingChanges()
        changes.set(.set("Changed"), for: .title)

        #expect(throws: MetadataWriteError.self) {
            try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)
        }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("Extended headers are rejected without touching the source")
    func rejectsExtendedHeader() throws {
        let file = try FixtureMP3.make(version: .v23, frames: [("TIT2", "Original")])
        defer { try? FileManager.default.removeItem(at: file) }
        var bytes = try Data(contentsOf: file)
        bytes[5] = 0x40
        try bytes.write(to: file, options: .atomic)
        let before = try Data(contentsOf: file)

        #expect(throws: MetadataWriteError.self) {
            try SafeMP3MetadataWriter.writeSynchronously(
                metadata: changedTitleMetadata,
                changes: changedTitleChanges,
                to: file
            )
        }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("ID3v2.4 footers are rejected without touching the source")
    func rejectsFooter() throws {
        let file = try FixtureMP3.make(version: .v24, frames: [("TIT2", "Original")])
        defer { try? FileManager.default.removeItem(at: file) }
        var bytes = try Data(contentsOf: file)
        bytes[5] = 0x10
        try bytes.write(to: file, options: .atomic)
        let before = try Data(contentsOf: file)

        #expect(throws: MetadataWriteError.self) {
            try SafeMP3MetadataWriter.writeSynchronously(
                metadata: changedTitleMetadata,
                changes: changedTitleChanges,
                to: file
            )
        }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("A tag whose declared size exceeds the file is rejected unchanged")
    func rejectsOversizedTagDeclaration() throws {
        let file = try FixtureMP3.make(version: .v24, frames: [("TIT2", "Original")])
        defer { try? FileManager.default.removeItem(at: file) }
        var bytes = try Data(contentsOf: file)
        bytes.replaceSubrange(6..<10, with: [0x00, 0x02, 0x00, 0x00])
        try bytes.write(to: file, options: .atomic)
        let before = try Data(contentsOf: file)

        #expect(throws: MetadataWriteError.self) {
            try SafeMP3MetadataWriter.writeSynchronously(
                metadata: changedTitleMetadata,
                changes: changedTitleChanges,
                to: file
            )
        }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("Invalid synchsafe sizes are rejected without touching the source")
    func rejectsInvalidSynchsafeSize() throws {
        let file = try FixtureMP3.make(version: .v24, frames: [("TIT2", "Original")])
        defer { try? FileManager.default.removeItem(at: file) }
        var bytes = try Data(contentsOf: file)
        bytes[6] = 0x80
        try bytes.write(to: file, options: .atomic)
        let before = try Data(contentsOf: file)

        #expect(throws: MetadataWriteError.self) {
            try SafeMP3MetadataWriter.writeSynchronously(
                metadata: changedTitleMetadata,
                changes: changedTitleChanges,
                to: file
            )
        }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("Missing and non-MPEG sources fail before a write")
    func rejectsMissingAndInvalidSources() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp3")
        #expect(throws: MetadataWriteError.self) {
            try SafeMP3MetadataWriter.writeSynchronously(
                metadata: changedTitleMetadata,
                changes: changedTitleChanges,
                to: missing
            )
        }

        let invalid = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp3")
        try Data("not MPEG audio".utf8).write(to: invalid)
        defer { try? FileManager.default.removeItem(at: invalid) }
        let before = try Data(contentsOf: invalid)
        #expect(throws: MetadataWriteError.self) {
            try SafeMP3MetadataWriter.writeSynchronously(
                metadata: changedTitleMetadata,
                changes: changedTitleChanges,
                to: invalid
            )
        }
        #expect(try Data(contentsOf: invalid) == before)
    }

    @Test("ID3v2.3 artwork replacement removes old covers and preserves other frames")
    func replacesArtwork() throws {
        let oldFront = try FixtureMP3.onePixelPNG()
        let oldBack = try FixtureMP3.onePixelJPEG()
        let replacementData = try FixtureMP3.solidPNG(width: 2, height: 3, color: .systemPurple)
        let unknown = FixtureMP3.rawFrame(
            id: "XART",
            content: Data([0xCA, 0xFE, 0xBA, 0xBE]),
            version: .v23
        )
        let file = try FixtureMP3.make(
            version: .v23,
            frames: [("TIT2", "Keep Me"), ("TPE1", "Artist")],
            rawFrames: [
                FixtureMP3.artworkFrame(data: oldFront, format: .png, type: 0x03, version: .v23),
                FixtureMP3.artworkFrame(data: oldBack, format: .jpeg, type: 0x04, version: .v23),
                unknown
            ]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)

        var metadata = try reader.read(from: file)
        let replacement = try EmbeddedArtwork.imported(from: replacementData)
        metadata.artworks = [replacement]
        var changes = PendingChanges()
        changes.setArtwork(.replace(replacement))

        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)

        let after = try Data(contentsOf: file)
        let reread = try reader.read(from: file)
        #expect(reread.title == "Keep Me")
        #expect(reread.artist == "Artist")
        #expect(reread.artworks.count == 1)
        #expect(reread.primaryArtwork?.data == replacementData)
        #expect(reread.primaryArtwork?.pixelWidth == 2)
        #expect(reread.primaryArtwork?.pixelHeight == 3)
        #expect(after.range(of: unknown) != nil)
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("ID3v2.4 artwork removal deletes every APIC frame only")
    func removesArtwork() throws {
        let png = try FixtureMP3.onePixelPNG()
        let jpeg = try FixtureMP3.onePixelJPEG()
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [("TIT2", "Still Here"), ("TALB", "Album")],
            rawFrames: [
                FixtureMP3.artworkFrame(data: png, format: .png, type: 0x03, version: .v24),
                FixtureMP3.artworkFrame(data: jpeg, format: .jpeg, type: 0x04, version: .v24)
            ]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)

        var metadata = try reader.read(from: file)
        metadata.artworks = []
        var changes = PendingChanges()
        changes.setArtwork(.remove)
        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)

        let after = try Data(contentsOf: file)
        let reread = try reader.read(from: file)
        #expect(reread.title == "Still Here")
        #expect(reread.album == "Album")
        #expect(reread.artworks.isEmpty)
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("ID3v2.4 writes JPEG artwork with its original encoding")
    func writesJPEGArtwork() throws {
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [("TIT2", "JPEG Cover")]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)
        let jpeg = try FixtureMP3.onePixelJPEG()
        let artwork = try EmbeddedArtwork.imported(from: jpeg)
        var metadata = try reader.read(from: file)
        metadata.artworks = [artwork]
        var changes = PendingChanges()
        changes.setArtwork(.replace(artwork))

        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)

        let after = try Data(contentsOf: file)
        let reread = try reader.read(from: file)
        #expect(reread.primaryArtwork?.format == .jpeg)
        #expect(reread.primaryArtwork?.data == jpeg)
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("Padded track numbers are encoded without changing audio")
    func writesPaddedTrackNumber() throws {
        let file = try FixtureMP3.make(
            version: .v24,
            frames: [("TIT2", "Numbered"), ("TRCK", "1/8")]
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let before = try Data(contentsOf: file)
        var metadata = try reader.read(from: file)
        metadata.apply(.set("03"), to: .trackNumber)
        metadata.apply(.set("12"), to: .totalTracks)
        var changes = PendingChanges()
        changes.set(.set("03"), for: .trackNumber)
        changes.set(.set("12"), for: .totalTracks)

        try SafeMP3MetadataWriter.writeSynchronously(metadata: metadata, changes: changes, to: file)

        let after = try Data(contentsOf: file)
        #expect(after.range(of: Data("03/12".utf8)) != nil)
        #expect(try reader.read(from: file).trackNumber == 3)
        #expect(FixtureMP3.audioPayload(before) == FixtureMP3.audioPayload(after))
    }

    @Test("An artwork edit participates in dirty, revert, and saved state")
    func artworkPendingState() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/artwork-state.mp3")
        var original = AudioMetadata.empty
        let first = try EmbeddedArtwork.imported(from: FixtureMP3.onePixelPNG())
        original.artworks = [first]
        var file = AudioFile(url: fileURL, metadata: original)
        let replacement = try EmbeddedArtwork.imported(
            from: FixtureMP3.solidPNG(width: 2, height: 2, color: .systemOrange)
        )

        file.applyArtwork(.replace(replacement))
        #expect(file.isDirty)
        #expect(file.isArtworkDirty)
        #expect(file.metadata.primaryArtwork == replacement)

        file.revert()
        #expect(!file.isDirty)
        #expect(file.metadata.primaryArtwork == first)

        file.applyArtwork(.remove)
        file.markSaved()
        #expect(!file.isDirty)
        #expect(file.originalMetadata.artworks.isEmpty)
    }

    private var changedTitleMetadata: AudioMetadata {
        var metadata = AudioMetadata.empty
        metadata.title = "Changed"
        return metadata
    }

    private var changedTitleChanges: PendingChanges {
        var changes = PendingChanges()
        changes.set(.set("Changed"), for: .title)
        return changes
    }
}

private enum FixtureMP3 {
    enum Version {
        case v23
        case v24

        var major: UInt8 { self == .v23 ? 3 : 4 }
    }

    static func make(
        version: Version,
        frames: [(String, String)],
        rawFrames: [Data] = []
    ) throws -> URL {
        let frameData = frames.reduce(into: Data()) { result, frame in
            result.append(makeTextFrame(id: frame.0, value: frame.1, version: version))
        }
        let allFrames = rawFrames.reduce(into: frameData) { $0.append($1) }

        var data = Data("ID3".utf8)
        data.append(contentsOf: [version.major, 0, 0])
        data.append(contentsOf: synchsafe(allFrames.count))
        data.append(allFrames)
        data.append(fakeAudioPayload())

        return try writeTemporary(data)
    }

    static func makeUntagged() throws -> URL {
        try writeTemporary(fakeAudioPayload())
    }

    private static func makeTextFrame(id: String, value: String, version: Version) -> Data {
        let content: Data
        switch version {
        case .v23:
            var utf16 = Data([1, 0xFF, 0xFE])
            utf16.append(value.data(using: .utf16LittleEndian) ?? Data())
            content = utf16
        case .v24:
            var utf8 = Data([3])
            utf8.append(Data(value.utf8))
            content = utf8
        }

        return rawFrame(id: id, content: content, version: version)
    }

    static func rawFrame(id: String, content: Data, version: Version) -> Data {
        var frame = Data(id.utf8)
        if version == .v24 {
            frame.append(contentsOf: synchsafe(content.count))
        } else {
            let size = UInt32(content.count).bigEndian
            withUnsafeBytes(of: size) { frame.append(contentsOf: $0) }
        }
        frame.append(contentsOf: [0, 0])
        frame.append(content)
        return frame
    }

    static func artworkFrame(
        data: Data,
        format: ArtworkFormat,
        type: UInt8,
        version: Version
    ) -> Data {
        var content = Data([0])
        content.append(Data(format.mimeType.utf8))
        content.append(contentsOf: [0, type, 0])
        content.append(data)
        return rawFrame(id: "APIC", content: content, version: version)
    }

    static func onePixelPNG() throws -> Data {
        try solidPNG(width: 1, height: 1, color: .systemRed)
    }

    static func onePixelJPEG() throws -> Data {
        guard let bitmap = bitmap(width: 1, height: 1, color: .systemBlue),
              let representation = bitmap.representation(
                using: .jpeg,
                properties: [.compressionFactor: 0.9]
              ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return representation
    }

    static func solidPNG(width: Int, height: Int, color: NSColor) throws -> Data {
        guard let bitmap = bitmap(width: width, height: height, color: color),
              let representation = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return representation
    }

    private static func bitmap(width: Int, height: Int, color: NSColor) -> NSBitmapImageRep? {
        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: representation)
        color.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return representation
    }

    static func audioPayload(_ data: Data) -> Data {
        guard data.count >= 10, data.prefix(3) == Data("ID3".utf8) else { return data }
        let size = data[6..<10].reduce(0) { ($0 << 7) | Int($1) }
        return data.subdata(in: (10 + size)..<data.count)
    }

    private static func synchsafe(_ value: Int) -> [UInt8] {
        [
            UInt8((value >> 21) & 0x7F),
            UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F),
            UInt8(value & 0x7F)
        ]
    }

    private static func fakeAudioPayload() -> Data {
        var data = Data([0xFF, 0xFB, 0x90, 0x64])
        data.append(Data(repeating: 0, count: 4_172))
        return data
    }

    private static func writeTemporary(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
        try data.write(to: url, options: .atomic)
        return url
    }
}
