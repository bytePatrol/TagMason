import Foundation

public struct AudioMetadata: Sendable, Equatable {
    public var title = ""
    public var artist = ""
    public var album = ""
    public var albumArtist = ""
    public var trackNumber: Int?
    public var totalTracks: Int?
    public var discNumber: Int?
    public var totalDiscs: Int?
    public var year: Int?
    public var genre = ""
    public var composer = ""
    public var comment = ""
    public var grouping = ""
    public var bpm: Int?
    public var copyright = ""
    public var publisher = ""
    public var encoder = ""
    public var isrc = ""
    public var sortTitle = ""
    public var sortArtist = ""
    public var sortAlbum = ""
    public var sortAlbumArtist = ""
    public var artworks: [EmbeddedArtwork] = []
    public private(set) var numericFieldWidths: [MetadataField: Int] = [:]
    public var duration: TimeInterval?
    public var bitrate: Int?
    public var fileSize: Int64?
    public var sampleRate: Double?
    public var channelCount: Int?
    public var codec = "MP3"
    public var creationDate: Date?
    public var modificationDate: Date?

    public static let empty = AudioMetadata()

    public init() {}

    public var primaryArtwork: EmbeddedArtwork? {
        artworks.first(where: { $0.pictureType == 0x03 }) ?? artworks.first
    }

    public func value(for field: MetadataField) -> String {
        switch field {
        case .title: title
        case .artist: artist
        case .album: album
        case .albumArtist: albumArtist
        case .trackNumber: formatted(trackNumber, for: field)
        case .totalTracks: formatted(totalTracks, for: field)
        case .discNumber: formatted(discNumber, for: field)
        case .totalDiscs: formatted(totalDiscs, for: field)
        case .year: formatted(year, for: field)
        case .genre: genre
        case .composer: composer
        case .comment: comment
        case .grouping: grouping
        case .bpm: formatted(bpm, for: field)
        case .copyright: copyright
        case .publisher: publisher
        case .encoder: encoder
        case .isrc: isrc
        case .sortTitle: sortTitle
        case .sortArtist: sortArtist
        case .sortAlbum: sortAlbum
        case .sortAlbumArtist: sortAlbumArtist
        }
    }

    public mutating func apply(_ edit: MetadataEdit, to field: MetadataField) {
        let stringValue: String?
        switch edit {
        case .set(let value): stringValue = value
        case .remove: stringValue = nil
        }

        switch field {
        case .title: title = stringValue ?? ""
        case .artist: artist = stringValue ?? ""
        case .album: album = stringValue ?? ""
        case .albumArtist: albumArtist = stringValue ?? ""
        case .trackNumber:
            trackNumber = stringValue.flatMap(Int.init)
            recordNumericWidth(stringValue, for: field)
        case .totalTracks:
            totalTracks = stringValue.flatMap(Int.init)
            recordNumericWidth(stringValue, for: field)
        case .discNumber:
            discNumber = stringValue.flatMap(Int.init)
            recordNumericWidth(stringValue, for: field)
        case .totalDiscs:
            totalDiscs = stringValue.flatMap(Int.init)
            recordNumericWidth(stringValue, for: field)
        case .year:
            year = stringValue.flatMap(Int.init)
            recordNumericWidth(stringValue, for: field)
        case .genre: genre = stringValue ?? ""
        case .composer: composer = stringValue ?? ""
        case .comment: comment = stringValue ?? ""
        case .grouping: grouping = stringValue ?? ""
        case .bpm:
            bpm = stringValue.flatMap(Int.init)
            recordNumericWidth(stringValue, for: field)
        case .copyright: copyright = stringValue ?? ""
        case .publisher: publisher = stringValue ?? ""
        case .encoder: encoder = stringValue ?? ""
        case .isrc: isrc = stringValue ?? ""
        case .sortTitle: sortTitle = stringValue ?? ""
        case .sortArtist: sortArtist = stringValue ?? ""
        case .sortAlbum: sortAlbum = stringValue ?? ""
        case .sortAlbumArtist: sortAlbumArtist = stringValue ?? ""
        }
    }

    private func formatted(_ number: Int?, for field: MetadataField) -> String {
        guard let number else { return "" }
        let value = String(number)
        let width = max(value.count, numericFieldWidths[field] ?? 0)
        return String(repeating: "0", count: width - value.count) + value
    }

    private mutating func recordNumericWidth(_ value: String?, for field: MetadataField) {
        guard let value, Int(value) != nil else {
            numericFieldWidths.removeValue(forKey: field)
            return
        }
        numericFieldWidths[field] = value.count
    }
}
