import Foundation

public enum MetadataField: String, CaseIterable, Identifiable, Sendable, Hashable {
    case title
    case artist
    case album
    case albumArtist
    case trackNumber
    case totalTracks
    case discNumber
    case totalDiscs
    case year
    case genre
    case composer
    case comment
    case grouping
    case bpm
    case copyright
    case publisher
    case encoder
    case isrc
    case sortTitle
    case sortArtist
    case sortAlbum
    case sortAlbumArtist

    public var id: Self { self }

    public var label: String {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .album: "Album"
        case .albumArtist: "Album Artist"
        case .trackNumber: "Track"
        case .totalTracks: "Total Tracks"
        case .discNumber: "Disc"
        case .totalDiscs: "Total Discs"
        case .year: "Year"
        case .genre: "Genre"
        case .composer: "Composer"
        case .comment: "Comment"
        case .grouping: "Grouping"
        case .bpm: "BPM"
        case .copyright: "Copyright"
        case .publisher: "Publisher"
        case .encoder: "Encoder"
        case .isrc: "ISRC"
        case .sortTitle: "Sort Title"
        case .sortArtist: "Sort Artist"
        case .sortAlbum: "Sort Album"
        case .sortAlbumArtist: "Sort Album Artist"
        }
    }

    public var isNumeric: Bool {
        switch self {
        case .trackNumber, .totalTracks, .discNumber, .totalDiscs, .year, .bpm: true
        default: false
        }
    }
}

public enum MetadataEdit: Sendable, Equatable {
    case set(String)
    case remove
}

public enum ArtworkEdit: Sendable, Equatable {
    case replace(EmbeddedArtwork)
    case remove
}

public struct PendingChanges: Sendable, Equatable {
    public private(set) var edits: [MetadataField: MetadataEdit] = [:]
    public private(set) var artworkEdit: ArtworkEdit?

    public init() {}

    public var isEmpty: Bool { edits.isEmpty && artworkEdit == nil }
    public var touchedFields: Set<MetadataField> { Set(edits.keys) }

    public mutating func set(_ edit: MetadataEdit, for field: MetadataField) {
        edits[field] = edit
    }

    public mutating func setArtwork(_ edit: ArtworkEdit?) {
        artworkEdit = edit
    }

    public mutating func removeAll() {
        edits.removeAll()
        artworkEdit = nil
    }
}
