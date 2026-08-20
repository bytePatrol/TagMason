import Foundation

public struct PlannedMetadataEdit: Sendable, Equatable, Identifiable {
    public let fileURL: URL
    public let values: [MetadataField: String]

    public var id: URL { fileURL.standardizedFileURL }

    public init(fileURL: URL, values: [MetadataField: String]) {
        self.fileURL = fileURL.standardizedFileURL
        self.values = values
    }
}

public struct AutoNumberingOptions: Sendable, Equatable {
    public var startNumber: Int
    public var padding: Int
    public var assignTotal: Bool
    public var resetPerFolder: Bool
    public var discNumber: Int?

    public init(
        startNumber: Int = 1,
        padding: Int = 2,
        assignTotal: Bool = true,
        resetPerFolder: Bool = false,
        discNumber: Int? = nil
    ) {
        self.startNumber = startNumber
        self.padding = padding
        self.assignTotal = assignTotal
        self.resetPerFolder = resetPerFolder
        self.discNumber = discNumber
    }
}

public enum MetadataToolError: LocalizedError, Sendable, Equatable {
    case noFiles
    case invalidStartNumber
    case invalidPadding
    case numberOutOfRange
    case emptyTemplate
    case unknownToken(String)
    case malformedPattern(String)
    case duplicateToken(String)
    case filenameDoesNotMatch(String)
    case emptyFindText
    case noTargets

    public var errorDescription: String? {
        switch self {
        case .noFiles: "Select at least one file."
        case .invalidStartNumber: "The starting track number must be between 0 and 9,999."
        case .invalidPadding: "Track-number padding must be between 1 and 6 digits."
        case .numberOutOfRange: "The generated track number exceeds 9,999."
        case .emptyTemplate: "Enter a filename template."
        case .unknownToken(let token): "Unknown token: %\(token)%"
        case .malformedPattern(let reason): "The filename pattern is invalid: \(reason)"
        case .duplicateToken(let token): "The token %\(token)% appears more than once."
        case .filenameDoesNotMatch(let filename): "\(filename) does not match the pattern."
        case .emptyFindText: "Enter text to find."
        case .noTargets: "Choose at least one field."
        }
    }
}

public enum AutoNumberingEngine {
    public static func plan(
        files: [AudioFile],
        options: AutoNumberingOptions
    ) throws -> [PlannedMetadataEdit] {
        guard !files.isEmpty else { throw MetadataToolError.noFiles }
        guard (0...9_999).contains(options.startNumber) else {
            throw MetadataToolError.invalidStartNumber
        }
        guard (1...6).contains(options.padding) else { throw MetadataToolError.invalidPadding }
        if let disc = options.discNumber, !(0...9_999).contains(disc) {
            throw MetadataToolError.numberOutOfRange
        }

        let totalsByFolder = Dictionary(grouping: files, by: { $0.url.deletingLastPathComponent().standardizedFileURL })
            .mapValues(\.count)
        var nextByFolder: [URL: Int] = [:]

        return try files.enumerated().map { index, file in
            let folder = file.url.deletingLastPathComponent().standardizedFileURL
            let number: Int
            let total: Int
            if options.resetPerFolder {
                number = nextByFolder[folder, default: options.startNumber]
                nextByFolder[folder] = number + 1
                total = totalsByFolder[folder, default: 0]
            } else {
                number = options.startNumber + index
                total = files.count
            }
            guard number <= 9_999 else { throw MetadataToolError.numberOutOfRange }

            var values: [MetadataField: String] = [
                .trackNumber: padded(number, width: options.padding)
            ]
            if options.assignTotal { values[.totalTracks] = String(total) }
            if let disc = options.discNumber { values[.discNumber] = String(disc) }
            return PlannedMetadataEdit(fileURL: file.url, values: values)
        }
    }

    private static func padded(_ number: Int, width: Int) -> String {
        let value = String(number)
        return String(repeating: "0", count: max(0, width - value.count)) + value
    }
}

public enum FilenameToken: String, CaseIterable, Sendable, Identifiable {
    case title, artist, album, albumartist, track, disc, year, genre, filename

    public var id: Self { self }

    public var placeholder: String { "%\(rawValue)%" }

    fileprivate var metadataField: MetadataField? {
        switch self {
        case .title: .title
        case .artist: .artist
        case .album: .album
        case .albumartist: .albumArtist
        case .track: .trackNumber
        case .disc: .discNumber
        case .year: .year
        case .genre: .genre
        case .filename: nil
        }
    }
}

public enum FilenameTemplateEngine {
    public static func plan(
        files: [AudioFile],
        template: String,
        illegalCharacterReplacement: String? = nil
    ) throws -> [FileRenamePreview] {
        guard !files.isEmpty else { throw MetadataToolError.noFiles }
        guard !template.isEmpty else { throw MetadataToolError.emptyTemplate }
        let operations = try files.map { file in
            var rendered = try render(template: template, file: file)
            if let replacement = illegalCharacterReplacement {
                rendered = rendered.map { character in
                    character == "/" || character == ":" || character == "\0"
                        ? replacement
                        : String(character)
                }.joined()
            }
            let sourceExtension = file.url.pathExtension.lowercased()
            let renderedURL = URL(fileURLWithPath: rendered)
            let filename: String
            if renderedURL.pathExtension.lowercased() == sourceExtension {
                filename = rendered
            } else if renderedURL.pathExtension.isEmpty {
                filename = rendered + "." + sourceExtension
            } else {
                // Treat an extension supplied by the template as part of the
                // stem so a tag operation can never change the media format.
                filename = rendered + "." + sourceExtension
            }
            return FileRenameOperation(
                source: file.url,
                destination: file.url.deletingLastPathComponent().appendingPathComponent(filename)
            )
        }
        return FileRenamePlanner.preview(operations)
    }

    public static func render(template: String, file: AudioFile) throws -> String {
        guard !template.isEmpty else { throw MetadataToolError.emptyTemplate }
        guard let expression = try? NSRegularExpression(pattern: #"%([A-Za-z]+)%"#) else {
            throw MetadataToolError.emptyTemplate
        }
        let range = NSRange(template.startIndex..<template.endIndex, in: template)
        let matches = expression.matches(in: template, range: range)
        var output = template

        for match in matches.reversed() {
            guard let tokenRange = Range(match.range(at: 1), in: template),
                  let completeRange = Range(match.range(at: 0), in: output) else { continue }
            let name = String(template[tokenRange]).lowercased()
            guard let token = FilenameToken(rawValue: name) else {
                throw MetadataToolError.unknownToken(name)
            }
            output.replaceSubrange(completeRange, with: value(for: token, file: file))
        }
        if output.contains("%") { throw MetadataToolError.malformedPattern("unpaired percent sign") }
        return output
    }

    private static func value(for token: FilenameToken, file: AudioFile) -> String {
        switch token {
        case .filename: file.url.deletingPathExtension().lastPathComponent
        case .title: file.metadata.value(for: .title)
        case .artist: file.metadata.value(for: .artist)
        case .album: file.metadata.value(for: .album)
        case .albumartist: file.metadata.value(for: .albumArtist)
        case .track: file.metadata.value(for: .trackNumber)
        case .disc: file.metadata.value(for: .discNumber)
        case .year: file.metadata.value(for: .year)
        case .genre: file.metadata.value(for: .genre)
        }
    }
}

public enum FilenameToTagEngine {
    public static let artistTitlePattern = "%artist% - %title%"

    public static let commonPatterns = [
        "%track% - %artist% - %title%",
        "%track% - %title%",
        artistTitlePattern
    ]

    /// Chooses the first common pattern that validly parses every selected
    /// filename. More specific, numeric-track patterns are tried before the
    /// broad artist/title form to avoid treating a track number as an artist.
    public static func suggestedPattern(for files: [AudioFile]) -> String? {
        commonPatterns.first { pattern in
            (try? plan(files: files, pattern: pattern)) != nil
        }
    }

    public static func plan(files: [AudioFile], pattern: String) throws -> [PlannedMetadataEdit] {
        guard !files.isEmpty else { throw MetadataToolError.noFiles }
        let parser = try FilenamePattern(pattern)
        return try files.map { file in
            let stem = file.url.deletingPathExtension().lastPathComponent
            guard let values = parser.parse(stem) else {
                throw MetadataToolError.filenameDoesNotMatch(file.filename)
            }
            return PlannedMetadataEdit(fileURL: file.url, values: values)
        }
    }

    /// Returns the best artist/title pair to use for online metadata lookup.
    ///
    /// Catalog searches require Artist + Title, but imported music videos are
    /// often untagged while still carrying a useful filename such as
    /// `Artist - Title.mp4`. This resolver keeps any explicit tag values and
    /// only fills blanks from safe, common filename patterns.
    public static func lookupIdentity(for file: AudioFile) -> (artist: String, title: String) {
        var artist = file.metadata.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        var title = file.metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard artist.isEmpty || title.isEmpty else { return (artist, title) }

        let stem = file.url.deletingPathExtension().lastPathComponent
        for pattern in commonPatterns {
            guard let parser = try? FilenamePattern(pattern),
                  let values = parser.parse(stem) else { continue }
            if artist.isEmpty, let parsedArtist = values[.artist]?.trimmingCharacters(in: .whitespacesAndNewlines) {
                artist = parsedArtist
            }
            if title.isEmpty, let parsedTitle = values[.title]?.trimmingCharacters(in: .whitespacesAndNewlines) {
                title = parsedTitle
            }
            if !artist.isEmpty, !title.isEmpty { break }
        }
        return (artist, title)
    }
}

private struct FilenamePattern {
    let expression: NSRegularExpression
    let fields: [MetadataField]

    init(_ pattern: String) throws {
        guard !pattern.isEmpty else { throw MetadataToolError.malformedPattern("enter a pattern") }
        guard let tokenExpression = try? NSRegularExpression(pattern: #"%([A-Za-z]+)%"#) else {
            throw MetadataToolError.malformedPattern("could not create the parser")
        }
        let fullRange = NSRange(pattern.startIndex..<pattern.endIndex, in: pattern)
        let matches = tokenExpression.matches(in: pattern, range: fullRange)
        guard !matches.isEmpty else { throw MetadataToolError.malformedPattern("include at least one token") }

        var regex = "^"
        var fields: [MetadataField] = []
        var previousEnd = pattern.startIndex
        for match in matches {
            guard let completeRange = Range(match.range(at: 0), in: pattern),
                  let nameRange = Range(match.range(at: 1), in: pattern) else {
                throw MetadataToolError.malformedPattern("invalid token range")
            }
            let literal = String(pattern[previousEnd..<completeRange.lowerBound])
            if literal.contains("%") {
                throw MetadataToolError.malformedPattern("unpaired or unknown percent token")
            }
            if literal.isEmpty, !fields.isEmpty {
                throw MetadataToolError.malformedPattern("put a separator between adjacent tokens")
            }
            regex += NSRegularExpression.escapedPattern(for: literal)
            let name = String(pattern[nameRange]).lowercased()
            guard let token = FilenameToken(rawValue: name), let field = token.metadataField else {
                throw MetadataToolError.unknownToken(name)
            }
            guard !fields.contains(field) else { throw MetadataToolError.duplicateToken(name) }
            fields.append(field)
            regex += field.isNumeric ? "([0-9]+)" : "(.+?)"
            previousEnd = completeRange.upperBound
        }
        regex += NSRegularExpression.escapedPattern(for: String(pattern[previousEnd...])) + "$"
        guard !String(pattern[previousEnd...]).contains("%") else {
            throw MetadataToolError.malformedPattern("unpaired percent sign")
        }
        do {
            expression = try NSRegularExpression(pattern: regex)
        } catch {
            throw MetadataToolError.malformedPattern(error.localizedDescription)
        }
        self.fields = fields
    }

    func parse(_ filename: String) -> [MetadataField: String]? {
        let searchRange = NSRange(filename.startIndex..<filename.endIndex, in: filename)
        guard let match = expression.firstMatch(in: filename, range: searchRange),
              match.range == searchRange else { return nil }
        var values: [MetadataField: String] = [:]
        for (index, field) in fields.enumerated() {
            guard let range = Range(match.range(at: index + 1), in: filename) else { return nil }
            let value = String(filename[range])
            if field.isNumeric, (Int(value) ?? -1) > 9_999 { return nil }
            values[field] = value
        }
        return values
    }
}

public enum TextFieldTarget: String, CaseIterable, Sendable, Identifiable, Codable {
    case title, artist, album, albumArtist, genre, composer, comment
    case grouping, copyright, publisher, encoder, isrc
    case sortTitle, sortArtist, sortAlbum, sortAlbumArtist
    case filename

    public var id: Self { self }

    public var label: String {
        switch self {
        case .albumArtist: "Album Artist"
        case .filename: "Filename"
        case .sortTitle: "Sort Title"
        case .sortArtist: "Sort Artist"
        case .sortAlbum: "Sort Album"
        case .sortAlbumArtist: "Sort Album Artist"
        default: rawValue.capitalized
        }
    }

    fileprivate var metadataField: MetadataField? {
        switch self {
        case .title: .title
        case .artist: .artist
        case .album: .album
        case .albumArtist: .albumArtist
        case .genre: .genre
        case .composer: .composer
        case .comment: .comment
        case .grouping: .grouping
        case .copyright: .copyright
        case .publisher: .publisher
        case .encoder: .encoder
        case .isrc: .isrc
        case .sortTitle: .sortTitle
        case .sortArtist: .sortArtist
        case .sortAlbum: .sortAlbum
        case .sortAlbumArtist: .sortAlbumArtist
        case .filename: nil
        }
    }
}

public enum TextCaseStyle: String, CaseIterable, Sendable, Identifiable, Codable {
    case lowercase, uppercase, titleCase, sentenceCase

    public var id: Self { self }
    public var label: String {
        switch self {
        case .lowercase: "lowercase"
        case .uppercase: "UPPERCASE"
        case .titleCase: "Title Case"
        case .sentenceCase: "Sentence case"
        }
    }
}

public struct WhitespaceOptions: Sendable, Equatable, Codable {
    public var trim: Bool
    public var collapseSpaces: Bool
    public var removeLineBreaks: Bool

    public init(trim: Bool = true, collapseSpaces: Bool = true, removeLineBreaks: Bool = true) {
        self.trim = trim
        self.collapseSpaces = collapseSpaces
        self.removeLineBreaks = removeLineBreaks
    }
}

public enum TextTransformOperation: Sendable, Equatable {
    case findReplace(find: String, replacement: String)
    case changeCase(TextCaseStyle)
    case whitespace(WhitespaceOptions)
}

public struct TextTransformationPlan: Sendable, Equatable {
    public let metadataEdits: [PlannedMetadataEdit]
    public let filenameChanges: [FileRenamePreview]

    public init(metadataEdits: [PlannedMetadataEdit], filenameChanges: [FileRenamePreview]) {
        self.metadataEdits = metadataEdits
        self.filenameChanges = filenameChanges
    }
}

public enum TextTransformationEngine {
    public static func plan(
        files: [AudioFile],
        targets: Set<TextFieldTarget>,
        operation: TextTransformOperation
    ) throws -> TextTransformationPlan {
        guard !files.isEmpty else { throw MetadataToolError.noFiles }
        guard !targets.isEmpty else { throw MetadataToolError.noTargets }
        if case .findReplace(let find, _) = operation, find.isEmpty {
            throw MetadataToolError.emptyFindText
        }

        var edits: [PlannedMetadataEdit] = []
        var renames: [FileRenameOperation] = []
        for file in files {
            var values: [MetadataField: String] = [:]
            for target in targets {
                if let field = target.metadataField {
                    let current = file.metadata.value(for: field)
                    let proposed = transform(current, operation: operation)
                    if proposed != current { values[field] = proposed }
                } else {
                    let current = file.url.deletingPathExtension().lastPathComponent
                    let proposed = transform(current, operation: operation)
                    if proposed != current {
                        renames.append(FileRenameOperation(
                            source: file.url,
                            destination: file.url.deletingLastPathComponent()
                                .appendingPathComponent(proposed + "." + file.url.pathExtension.lowercased())
                        ))
                    }
                }
            }
            if !values.isEmpty { edits.append(PlannedMetadataEdit(fileURL: file.url, values: values)) }
        }
        return TextTransformationPlan(
            metadataEdits: edits,
            filenameChanges: FileRenamePlanner.preview(renames)
        )
    }

    public static func transform(_ value: String, operation: TextTransformOperation) -> String {
        switch operation {
        case .findReplace(let find, let replacement):
            return value.replacingOccurrences(of: find, with: replacement)
        case .changeCase(let style):
            switch style {
            case .lowercase: return value.localizedLowercase
            case .uppercase: return value.localizedUppercase
            case .titleCase: return value.localizedCapitalized
            case .sentenceCase:
                guard let first = value.first else { return value }
                return String(first).localizedUppercase + value.dropFirst().localizedLowercase
            }
        case .whitespace(let options):
            var result = value
            if options.removeLineBreaks {
                result = result.replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
            }
            if options.collapseSpaces,
               let expression = try? NSRegularExpression(pattern: #"[ \t]+"#) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = expression.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
            }
            if options.trim { result = result.trimmingCharacters(in: .whitespacesAndNewlines) }
            return result
        }
    }
}
