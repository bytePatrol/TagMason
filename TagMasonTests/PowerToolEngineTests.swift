import Foundation
import Testing
@testable import TagMasonCore

struct MetadataToolEngineTests {
    @Test("Auto numbering follows visible order and preserves padding")
    func autoNumbering() throws {
        let files = [
            makeFile("third.mp3"), makeFile("first.mp3"), makeFile("second.mp3")
        ]
        let plan = try AutoNumberingEngine.plan(
            files: files,
            options: AutoNumberingOptions(
                startNumber: 7,
                padding: 2,
                assignTotal: true,
                discNumber: 2
            )
        )

        #expect(plan.map { $0.values[.trackNumber] } == ["07", "08", "09"])
        #expect(plan.allSatisfy { $0.values[.totalTracks] == "3" })
        #expect(plan.allSatisfy { $0.values[.discNumber] == "2" })

        var file = files[0]
        file.apply(.set(plan[0].values[.trackNumber] ?? ""), to: .trackNumber)
        #expect(file.metadata.trackNumber == 7)
        #expect(file.metadata.value(for: .trackNumber) == "07")
        #expect(file.trackDisplay == "07")
    }

    @Test("Auto numbering resets and calculates totals per folder")
    func autoNumberingByFolder() throws {
        let root = URL(fileURLWithPath: "/tmp/numbering")
        let files = [
            makeFile("a.mp3", folder: root.appendingPathComponent("Disc 1")),
            makeFile("b.mp3", folder: root.appendingPathComponent("Disc 2")),
            makeFile("c.mp3", folder: root.appendingPathComponent("Disc 1"))
        ]
        let plan = try AutoNumberingEngine.plan(
            files: files,
            options: AutoNumberingOptions(
                startNumber: 1,
                padding: 2,
                assignTotal: true,
                resetPerFolder: true
            )
        )

        #expect(plan.map { $0.values[.trackNumber] } == ["01", "01", "02"])
        #expect(plan.map { $0.values[.totalTracks] } == ["2", "1", "2"])
    }

    @Test("Tag to filename renders all supported tokens")
    func tagToFilename() throws {
        var metadata = AudioMetadata.empty
        metadata.title = "Digital Love"
        metadata.artist = "Daft Punk"
        metadata.album = "Discovery"
        metadata.apply(.set("03"), to: .trackNumber)
        let file = AudioFile(
            url: URL(fileURLWithPath: "/Music/source.mp3"),
            metadata: metadata
        )

        let rendered = try FilenameTemplateEngine.render(
            template: "%track% - %artist% - %title%",
            file: file
        )
        #expect(rendered == "03 - Daft Punk - Digital Love")
        let preview = try FilenameTemplateEngine.plan(
            files: [file],
            template: "%track% - %artist% - %title%"
        )
        #expect(preview[0].operation.destination.lastPathComponent == "03 - Daft Punk - Digital Love.mp3")
        #expect(preview[0].issue == nil)
    }

    @Test("Filename to tag parses Unicode and numeric fields")
    func filenameToTag() throws {
        let file = makeFile("03 - 宇多田ヒカル - 光.mp3")
        let plan = try FilenameToTagEngine.plan(
            files: [file],
            pattern: "%track% - %artist% - %title%"
        )

        #expect(plan[0].values[.trackNumber] == "03")
        #expect(plan[0].values[.artist] == "宇多田ヒカル")
        #expect(plan[0].values[.title] == "光")
    }

    @Test("Artist-title MP4 filenames are detected and parsed in one step")
    func artistTitleMusicVideos() throws {
        let files = [
            makeFile("Wilson Phillips - Hold On.mp4"),
            makeFile("Richard Marx - Right Here Waiting.mp4"),
            makeFile("Halsey - Gasoline.mp4")
        ]

        #expect(FilenameToTagEngine.suggestedPattern(for: files) == "%artist% - %title%")
        let plan = try FilenameToTagEngine.plan(
            files: files,
            pattern: FilenameToTagEngine.artistTitlePattern
        )

        #expect(plan.map { $0.values[.artist] } == ["Wilson Phillips", "Richard Marx", "Halsey"])
        #expect(plan.map { $0.values[.title] } == ["Hold On", "Right Here Waiting", "Gasoline"])
        #expect(plan.allSatisfy { $0.values.count == 2 })
    }

    @Test("Catalog lookup identity falls back to artist-title MP4 filenames")
    func lookupIdentityFallsBackToFilename() {
        let file = makeFile("PRESIDENT - Angel Wings.mp4")
        let identity = FilenameToTagEngine.lookupIdentity(for: file)

        #expect(identity.artist == "PRESIDENT")
        #expect(identity.title == "Angel Wings")
    }

    @Test("Catalog lookup identity preserves existing tag values")
    func lookupIdentityPreservesExistingTags() {
        var metadata = AudioMetadata.empty
        metadata.artist = "Tagged Artist"
        metadata.title = "Tagged Title"
        let file = AudioFile(
            url: URL(fileURLWithPath: "/Music/Wrong Artist - Wrong Title.mp4"),
            metadata: metadata
        )
        let identity = FilenameToTagEngine.lookupIdentity(for: file)

        #expect(identity.artist == "Tagged Artist")
        #expect(identity.title == "Tagged Title")
    }

    @Test("Pattern detection prefers a numeric track prefix when present")
    func detectsTrackArtistTitle() {
        let files = [makeFile("03 - Artist Name - Song Name.mp4")]
        #expect(FilenameToTagEngine.suggestedPattern(for: files) == "%track% - %artist% - %title%")
    }

    @Test("Pattern detection does not mistake a numeric track prefix for an artist")
    func detectsTrackTitle() {
        let files = [makeFile("03 - Song Name.mp4")]
        #expect(FilenameToTagEngine.suggestedPattern(for: files) == "%track% - %title%")
    }

    @Test("Tag to filename replaces illegal macOS filename characters")
    func tagToFilenameSanitizes() throws {
        var metadata = AudioMetadata.empty
        metadata.title = "AC/DC: Live"
        let file = AudioFile(url: URL(fileURLWithPath: "/Music/source.mp3"), metadata: metadata)
        let preview = try FilenameTemplateEngine.plan(
            files: [file],
            template: "%title%",
            illegalCharacterReplacement: "-"
        )
        #expect(preview[0].operation.destination.lastPathComponent == "AC-DC- Live.mp3")
        #expect(preview[0].issue == nil)
    }

    @Test("Filename parser reports non-matching files")
    func filenamePatternMismatch() {
        #expect(throws: MetadataToolError.self) {
            _ = try FilenameToTagEngine.plan(
                files: [makeFile("unstructured.mp3")],
                pattern: "%track% - %artist% - %title%"
            )
        }
    }

    @Test("Text cleanup previews metadata and filename changes")
    func textCleanup() throws {
        var metadata = AudioMetadata.empty
        metadata.title = "  DIGITAL   LOVE\n"
        metadata.artist = "DAFT PUNK"
        let file = AudioFile(url: URL(fileURLWithPath: "/Music/TRACK   03.mp3"), metadata: metadata)
        let whitespace = WhitespaceOptions(trim: true, collapseSpaces: true, removeLineBreaks: true)

        let plan = try TextTransformationEngine.plan(
            files: [file],
            targets: [.title, .filename],
            operation: .whitespace(whitespace)
        )
        #expect(plan.metadataEdits[0].values[.title] == "DIGITAL LOVE")
        #expect(plan.filenameChanges[0].operation.destination.lastPathComponent == "TRACK 03.mp3")

        #expect(TextTransformationEngine.transform(
            "DAFT PUNK",
            operation: .changeCase(.titleCase)
        ) == "Daft Punk")
        #expect(TextTransformationEngine.transform(
            "Song ft. Guest",
            operation: .findReplace(find: "ft.", replacement: "feat.")
        ) == "Song feat. Guest")
    }

    @Test("Returning a text field to its original value keeps a pending artwork edit")
    func textRevertKeepsArtworkEdit() throws {
        var metadata = AudioMetadata.empty
        metadata.title = "Original"
        let artwork = try EmbeddedArtwork.imported(from: FixtureImage.png())
        var file = AudioFile(url: URL(fileURLWithPath: "/Music/a.mp3"), metadata: metadata)
        file.applyArtwork(.replace(artwork))
        file.apply(.set("Changed"), to: .title)
        file.apply(.set("Original"), to: .title)

        #expect(file.isArtworkDirty)
        #expect(file.pendingChanges.edits.isEmpty)
    }

    @Test("Saved action groups combine ordered cleanup steps into one plan")
    func actionGroups() throws {
        var metadata = AudioMetadata.empty
        metadata.title = "  digital_love  "
        metadata.artist = "DAFT   PUNK"
        let file = AudioFile(url: URL(fileURLWithPath: "/Music/track_03.mp3"), metadata: metadata)
        let group = SavedActionGroup(
            name: "Cleanup",
            steps: [
                SavedActionStep(recipe: .trimText),
                SavedActionStep(recipe: .replaceUnderscores),
                SavedActionStep(recipe: .collapseSpaces),
                SavedActionStep(recipe: .titleCaseTitles)
            ]
        )
        let plan = try ActionGroupEngine.plan(files: [file], group: group)
        #expect(plan.metadataEdits[0].values[.title] == "Digital Love")
        #expect(plan.metadataEdits[0].values[.artist] == "DAFT PUNK")
        #expect(plan.filenameChanges[0].operation.destination.lastPathComponent == "track 03.mp3")
        #expect(plan.filenameChanges[0].issue == nil)

        let encoded = try JSONEncoder().encode(group)
        #expect(try JSONDecoder().decode(SavedActionGroup.self, from: encoded) == group)
    }

    private func makeFile(
        _ filename: String,
        folder: URL = URL(fileURLWithPath: "/Music")
    ) -> AudioFile {
        AudioFile(url: folder.appendingPathComponent(filename), metadata: .empty)
    }
}

private enum FixtureImage {
    static func png() -> Data {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=") ?? Data()
    }
}

struct SafeFileRenamerTests {
    @Test("Renamer safely swaps filenames without overwriting either file")
    func swapsFilenames() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("one.mp3")
        let second = directory.appendingPathComponent("two.mp3")
        try Data("ONE".utf8).write(to: first)
        try Data("TWO".utf8).write(to: second)

        let operations = [
            FileRenameOperation(source: first, destination: second),
            FileRenameOperation(source: second, destination: first)
        ]
        #expect(FileRenamePlanner.preview(operations).allSatisfy { $0.canApply })
        try SafeFileRenamer.renameSynchronously(operations)

        #expect(try Data(contentsOf: first) == Data("TWO".utf8))
        #expect(try Data(contentsOf: second) == Data("ONE".utf8))
    }

    @Test("Renamer rejects an existing destination without modifying sources")
    func rejectsCollision() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mp3")
        let destination = directory.appendingPathComponent("existing.mp3")
        try Data("SOURCE".utf8).write(to: source)
        try Data("EXISTING".utf8).write(to: destination)
        let operation = FileRenameOperation(source: source, destination: destination)

        #expect(FileRenamePlanner.preview([operation])[0].issue != nil)
        #expect(throws: FileRenameError.self) {
            try SafeFileRenamer.renameSynchronously([operation])
        }
        #expect(try Data(contentsOf: source) == Data("SOURCE".utf8))
        #expect(try Data(contentsOf: destination) == Data("EXISTING".utf8))
    }

    @Test("Planner detects duplicate and illegal destinations")
    func plannerValidation() {
        let directory = URL(fileURLWithPath: "/Music")
        let duplicate = directory.appendingPathComponent("same.mp3")
        let previews = FileRenamePlanner.preview([
            FileRenameOperation(source: directory.appendingPathComponent("a.mp3"), destination: duplicate),
            FileRenameOperation(source: directory.appendingPathComponent("b.mp3"), destination: duplicate)
        ])
        #expect(previews.allSatisfy { $0.issue != nil })

        let illegal = FileRenamePlanner.preview([
            FileRenameOperation(
                source: directory.appendingPathComponent("a.mp3"),
                destination: directory.appendingPathComponent("bad:name.mp3")
            )
        ])
        #expect(illegal[0].issue != nil)
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TagMasonRenameTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
