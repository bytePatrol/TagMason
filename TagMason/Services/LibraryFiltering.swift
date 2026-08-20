import Foundation

public enum LibrarySmartFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case modified
    case errors
    case missingTitle
    case missingArtist
    case missingMetadata
    case missingAlbum
    case missingTrack
    case missingYear
    case missingGenre
    case missingArtwork
    case metadataIssues
    case potentialDuplicates

    public var id: Self { self }

    public var label: String {
        switch self {
        case .all: "All Files"
        case .modified: "Modified"
        case .errors: "Errors"
        case .missingTitle: "Missing Title"
        case .missingArtist: "Missing Artist"
        case .missingMetadata: "Missing Tags"
        case .missingAlbum: "Missing Album"
        case .missingTrack: "Missing Track"
        case .missingYear: "Missing Year"
        case .missingGenre: "Missing Genre"
        case .missingArtwork: "Missing Artwork"
        case .metadataIssues: "Metadata Issues"
        case .potentialDuplicates: "Potential Duplicates"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: "music.note.list"
        case .modified: "pencil"
        case .errors: "exclamationmark.triangle"
        case .missingMetadata: "exclamationmark.triangle"
        case .missingArtwork: "photo.badge.exclamationmark"
        case .metadataIssues: "checklist.unchecked"
        case .potentialDuplicates: "square.on.square"
        default: "questionmark.circle"
        }
    }

    public func matches(_ file: AudioFile) -> Bool {
        matches(file, analysis: .empty)
    }

    public func matches(_ file: AudioFile, analysis: LibraryAnalysis) -> Bool {
        switch self {
        case .all: true
        case .modified: file.isDirty
        case .errors: file.errorMessage != nil
        case .missingTitle: file.metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .missingArtist: file.metadata.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .missingMetadata:
            file.metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            file.metadata.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            file.metadata.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            file.metadata.trackNumber == nil ||
            file.metadata.year == nil ||
            file.metadata.genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            file.metadata.artworks.isEmpty
        case .missingAlbum: file.metadata.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .missingTrack: file.metadata.trackNumber == nil
        case .missingYear: file.metadata.year == nil
        case .missingGenre: file.metadata.genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .missingArtwork: file.metadata.artworks.isEmpty
        case .metadataIssues: analysis.issueIDs.contains(file.id)
        case .potentialDuplicates: analysis.duplicateIDs.contains(file.id)
        }
    }
}

public struct LibraryAnalysis: Sendable, Equatable {
    public let issuesByFile: [AudioFile.ID: [String]]
    public let duplicateIDs: Set<AudioFile.ID>

    public static let empty = LibraryAnalysis(issuesByFile: [:], duplicateIDs: [])
    public var issueIDs: Set<AudioFile.ID> { Set(issuesByFile.keys) }

    public init(issuesByFile: [AudioFile.ID: [String]], duplicateIDs: Set<AudioFile.ID>) {
        self.issuesByFile = issuesByFile
        self.duplicateIDs = duplicateIDs
    }
}

public enum LibraryAnalyzer {
    public static func analyze(_ files: [AudioFile]) -> LibraryAnalysis {
        var issues: [AudioFile.ID: [String]] = [:]
        for file in files {
            let fileIssues = issuesForIndividualFile(file)
            if !fileIssues.isEmpty { issues[file.id] = fileIssues }
        }

        let albumTrackGroups = Dictionary(grouping: files) { file in
            let metadata = file.metadata
            guard let track = metadata.trackNumber,
                  !metadata.album.isEmpty else { return "" }
            return [metadata.albumArtist.isEmpty ? metadata.artist : metadata.albumArtist,
                    metadata.album, String(metadata.discNumber ?? 1), String(track)]
                .map(normalize).joined(separator: "|")
        }
        for (key, matches) in albumTrackGroups where !key.isEmpty && matches.count > 1 {
            for file in matches {
                issues[file.id, default: []].append("Duplicate track number within the same album and disc")
            }
        }

        let duplicateGroups = Dictionary(grouping: files) { file in
            let artist = normalize(file.metadata.artist)
            let title = normalize(file.metadata.title)
            return artist.isEmpty || title.isEmpty ? "" : "\(artist)|\(title)"
        }
        var duplicateIDs = Set<AudioFile.ID>()
        for (key, matches) in duplicateGroups where !key.isEmpty && matches.count > 1 {
            duplicateIDs.formUnion(matches.map(\.id))
        }
        return LibraryAnalysis(issuesByFile: issues, duplicateIDs: duplicateIDs)
    }

    private static func issuesForIndividualFile(_ file: AudioFile) -> [String] {
        let metadata = file.metadata
        var issues: [String] = []
        if let track = metadata.trackNumber, let total = metadata.totalTracks, track > total {
            issues.append("Track number is greater than total tracks")
        }
        if let disc = metadata.discNumber, let total = metadata.totalDiscs, disc > total {
            issues.append("Disc number is greater than total discs")
        }
        let textFields: [(String, String)] = [
            ("Title", metadata.title), ("Artist", metadata.artist), ("Album", metadata.album),
            ("Album Artist", metadata.albumArtist), ("Genre", metadata.genre),
            ("Composer", metadata.composer), ("Comment", metadata.comment),
            ("Grouping", metadata.grouping), ("Publisher", metadata.publisher), ("ISRC", metadata.isrc)
        ]
        for (label, value) in textFields where !value.isEmpty {
            if value != value.trimmingCharacters(in: .whitespacesAndNewlines) {
                issues.append("\(label) has leading or trailing whitespace")
            }
            if value.contains("\n") || value.contains("\r") {
                issues.append("\(label) contains a line break")
            }
        }
        return issues
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum LibrarySearch {
    public static func matches(_ file: AudioFile, query: String) -> Bool {
        let terms = tokenize(query).map(normalize)
        guard !terms.isEmpty else { return true }

        let metadata = file.metadata
        let searchableText = normalize([
            file.filename,
            metadata.title,
            metadata.artist,
            metadata.album,
            metadata.albumArtist,
            metadata.genre,
            metadata.composer,
            metadata.comment,
            metadata.grouping,
            metadata.copyright,
            metadata.publisher,
            metadata.encoder,
            metadata.isrc,
            metadata.sortTitle,
            metadata.sortArtist,
            metadata.sortAlbum,
            metadata.sortAlbumArtist,
            metadata.value(for: .trackNumber),
            metadata.value(for: .year),
            file.url.path
        ].joined(separator: " "))
        return terms.allSatisfy { term in
            advancedMatch(file, term: term) ?? searchableText.contains(term)
        }
    }

    private static func advancedMatch(_ file: AudioFile, term: String) -> Bool? {
        if let colon = term.firstIndex(of: ":") {
            let field = String(term[..<colon])
            let expected = String(term[term.index(after: colon)...])
            guard !expected.isEmpty, let actual = stringValue(field, file: file) else { return false }
            return actual.contains(expected)
        }

        for operation in [">=", "<=", "!=", ">", "<", "="] {
            guard let range = term.range(of: operation), range.lowerBound != term.startIndex else { continue }
            let field = String(term[..<range.lowerBound])
            let expected = String(term[range.upperBound...])
            if let actual = numericValue(field, file: file), let target = Double(expected) {
                switch operation {
                case ">=": return actual >= target
                case "<=": return actual <= target
                case "!=": return actual != target
                case ">": return actual > target
                case "<": return actual < target
                default: return actual == target
                }
            }
            if let actual = stringValue(field, file: file) {
                return operation == "!=" ? actual != expected : operation == "=" ? actual == expected : false
            }
            return false
        }
        return nil
    }

    private static func stringValue(_ field: String, file: AudioFile) -> String? {
        switch field {
        case "filename": normalize(file.filename)
        case "title": normalize(file.metadata.title)
        case "artist": normalize(file.metadata.artist)
        case "album": normalize(file.metadata.album)
        case "albumartist": normalize(file.metadata.albumArtist)
        case "genre": normalize(file.metadata.genre)
        case "composer": normalize(file.metadata.composer)
        case "comment": normalize(file.metadata.comment)
        case "grouping": normalize(file.metadata.grouping)
        case "isrc": normalize(file.metadata.isrc)
        case "path": normalize(file.url.path)
        case "modified": file.isDirty ? "true" : "false"
        case "artwork": file.metadata.artworks.isEmpty ? "false" : "true"
        case "error": file.errorMessage == nil ? "false" : "true"
        default: nil
        }
    }

    private static func numericValue(_ field: String, file: AudioFile) -> Double? {
        switch field {
        case "year": file.metadata.year.map(Double.init)
        case "track": file.metadata.trackNumber.map(Double.init)
        case "disc": file.metadata.discNumber.map(Double.init)
        case "bpm": file.metadata.bpm.map(Double.init)
        case "bitrate": file.metadata.bitrate.map(Double.init)
        case "duration": file.metadata.duration
        case "size": file.metadata.fileSize.map(Double.init)
        default: nil
        }
    }

    private static func tokenize(_ query: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quoted = false
        for character in query {
            if character == "\"" { quoted.toggle(); continue }
            if character.isWhitespace, !quoted {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}
