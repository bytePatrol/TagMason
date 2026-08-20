import Foundation
import Testing
@testable import TagMasonCore

struct LibraryFilteringTests {
    @Test("Search matches common fields, multiple terms, and folded Unicode")
    func search() {
        var metadata = AudioMetadata.empty
        metadata.title = "Déjà Vu"
        metadata.artist = "Beyoncé"
        metadata.album = "Live Album"
        metadata.genre = "R&B"
        let file = AudioFile(url: URL(fileURLWithPath: "/Music/Track 01.mp3"), metadata: metadata)

        #expect(LibrarySearch.matches(file, query: "deja beyonce"))
        #expect(LibrarySearch.matches(file, query: "track r&b"))
        #expect(!LibrarySearch.matches(file, query: "studio"))
        #expect(LibrarySearch.matches(file, query: ""))
        #expect(LibrarySearch.matches(file, query: "artist:\"Beyoncé\" album:live"))
        #expect(!LibrarySearch.matches(file, query: "year<2000"))
    }

    @Test("Advanced search handles numeric and boolean comparisons")
    func advancedSearch() {
        var metadata = AudioMetadata.empty
        metadata.title = "Song"
        metadata.year = 1998
        metadata.trackNumber = 4
        metadata.bitrate = 320
        var file = AudioFile(url: URL(fileURLWithPath: "/Music/song.mp3"), metadata: metadata)
        file.apply(.set("Edited"), to: .title)

        #expect(LibrarySearch.matches(file, query: "year<2000 bitrate>=256 modified:true artwork:false"))
        #expect(!LibrarySearch.matches(file, query: "track>10"))
        #expect(LibrarySearch.matches(file, query: "title=edited"))
    }

    @Test("Smart filters use pending metadata and artwork state")
    func smartFilters() {
        var metadata = AudioMetadata.empty
        metadata.title = "Song"
        metadata.artist = "Artist"
        var file = AudioFile(url: URL(fileURLWithPath: "/Music/song.mp3"), metadata: metadata)

        #expect(LibrarySmartFilter.missingAlbum.matches(file))
        #expect(LibrarySmartFilter.missingArtwork.matches(file))
        #expect(!LibrarySmartFilter.missingTitle.matches(file))

        file.apply(.set("Album"), to: .album)
        #expect(LibrarySmartFilter.modified.matches(file))
        #expect(!LibrarySmartFilter.missingAlbum.matches(file))
    }

    @Test("Discovery respects recursion and hidden-file preferences")
    func discoveryPreferences() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TagMasonDiscovery-\(UUID().uuidString)")
        let nested = root.appendingPathComponent("Nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data().write(to: root.appendingPathComponent("visible.mp3"))
        try Data().write(to: root.appendingPathComponent(".hidden.mp3"))
        try Data().write(to: nested.appendingPathComponent("nested.mp3"))

        let discovery = MP3DiscoveryService()
        let flat = await discovery.discoverMP3s(at: [root], recursively: false)
        #expect(flat.map(\.lastPathComponent) == ["visible.mp3"])

        let recursive = await discovery.discoverMP3s(at: [root])
        #expect(Set(recursive.map(\.lastPathComponent)) == ["visible.mp3", "nested.mp3"])

        let includingHidden = await discovery.discoverMP3s(
            at: [root],
            recursively: false,
            includeHiddenFiles: true
        )
        #expect(Set(includingHidden.map(\.lastPathComponent)) == ["visible.mp3", ".hidden.mp3"])
    }

    @Test("Analyzer reports invalid positions, whitespace, and strong duplicates")
    func analysis() {
        var firstMetadata = AudioMetadata.empty
        firstMetadata.title = " Same Song "
        firstMetadata.artist = "Artist"
        firstMetadata.album = "Album"
        firstMetadata.trackNumber = 12
        firstMetadata.totalTracks = 10
        let first = AudioFile(url: URL(fileURLWithPath: "/Music/a.mp3"), metadata: firstMetadata)

        var secondMetadata = firstMetadata
        secondMetadata.title = "Same Song"
        secondMetadata.trackNumber = 2
        let second = AudioFile(url: URL(fileURLWithPath: "/Music/b.mp3"), metadata: secondMetadata)
        let analysis = LibraryAnalyzer.analyze([first, second])

        #expect(analysis.issueIDs.contains(first.id))
        #expect(analysis.issuesByFile[first.id]?.contains("Track number is greater than total tracks") == true)
        #expect(analysis.duplicateIDs == [first.id, second.id])
        #expect(LibrarySmartFilter.metadataIssues.matches(first, analysis: analysis))
        #expect(LibrarySmartFilter.potentialDuplicates.matches(second, analysis: analysis))
    }

    @Test("Filtering and analysis remain practical for ten thousand files", .timeLimit(.minutes(1)))
    func largeLibraryPerformance() {
        let files = (0..<10_000).map { index -> AudioFile in
            var metadata = AudioMetadata.empty
            metadata.title = "Track \(index)"
            metadata.artist = "Artist \(index % 250)"
            metadata.album = "Album \(index % 100)"
            metadata.trackNumber = index % 20 + 1
            return AudioFile(
                url: URL(fileURLWithPath: "/Music/\(index).mp3"),
                metadata: metadata
            )
        }
        let analysis = LibraryAnalyzer.analyze(files)
        let matches = files.filter { LibrarySearch.matches($0, query: "artist:42 track>5") }
        #expect(!analysis.issueIDs.isEmpty)
        #expect(!matches.isEmpty)
    }
}
