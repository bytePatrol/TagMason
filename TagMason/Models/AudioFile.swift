import Foundation

public struct AudioFile: Identifiable, Sendable, Hashable {
    public private(set) var url: URL
    public private(set) var originalMetadata: AudioMetadata
    public private(set) var metadata: AudioMetadata
    public private(set) var pendingChanges: PendingChanges
    public var errorMessage: String?

    public var id: URL { url.standardizedFileURL }
    public var filename: String { url.lastPathComponent }
    public var title: String { metadata.title }
    public var artist: String { metadata.artist }
    public var album: String { metadata.album }
    public var albumArtist: String { metadata.albumArtist }
    public var genre: String { metadata.genre }
    public var trackSortValue: Int { metadata.trackNumber ?? 0 }
    public var yearSortValue: Int { metadata.year ?? 0 }
    public var durationSortValue: TimeInterval { metadata.duration ?? 0 }
    public var bitrateSortValue: Int { metadata.bitrate ?? 0 }
    public var fileSizeSortValue: Int64 { metadata.fileSize ?? 0 }
    public var sampleRateSortValue: Double { metadata.sampleRate ?? 0 }
    public var path: String { url.path }

    public init(url: URL, metadata: AudioMetadata) {
        self.url = url
        self.originalMetadata = metadata
        self.metadata = metadata
        self.pendingChanges = PendingChanges()
        self.errorMessage = nil
    }

    public var isDirty: Bool { !pendingChanges.isEmpty }
    public var isArtworkDirty: Bool { pendingChanges.artworkEdit != nil }

    public mutating func apply(_ edit: MetadataEdit, to field: MetadataField) {
        metadata.apply(edit, to: field)
        if metadata.value(for: field) == originalMetadata.value(for: field) {
            var remaining = pendingChanges.edits
            remaining.removeValue(forKey: field)
            var rebuilt = PendingChanges()
            for (key, value) in remaining { rebuilt.set(value, for: key) }
            rebuilt.setArtwork(pendingChanges.artworkEdit)
            pendingChanges = rebuilt
        } else {
            pendingChanges.set(edit, for: field)
        }
        errorMessage = nil
    }

    public mutating func applyArtwork(_ edit: ArtworkEdit) {
        switch edit {
        case .replace(let artwork): metadata.artworks = [artwork]
        case .remove: metadata.artworks = []
        }
        pendingChanges.setArtwork(metadata.artworks == originalMetadata.artworks ? nil : edit)
        errorMessage = nil
    }

    public mutating func revert() {
        metadata = originalMetadata
        pendingChanges.removeAll()
        errorMessage = nil
    }

    public mutating func markSaved() {
        originalMetadata = metadata
        pendingChanges.removeAll()
        errorMessage = nil
    }

    public mutating func move(to newURL: URL) {
        url = newURL.standardizedFileURL
        errorMessage = nil
    }

    public var trackDisplay: String {
        let track = metadata.value(for: .trackNumber)
        guard !track.isEmpty else { return "—" }
        let total = metadata.value(for: .totalTracks)
        return total.isEmpty ? track : "\(track)/\(total)"
    }

    public var yearDisplay: String {
        let value = metadata.value(for: .year)
        return value.isEmpty ? "—" : value
    }

    public var durationDisplay: String {
        guard let duration = metadata.duration, duration.isFinite, duration > 0 else { return "—" }
        let seconds = Int(duration.rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    public var bitrateDisplay: String {
        guard let bitrate = metadata.bitrate, bitrate > 0 else { return "—" }
        return "\(bitrate) kbps"
    }

    public var fileSizeDisplay: String {
        guard let fileSize = metadata.fileSize else { return "—" }
        return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    public var sampleRateDisplay: String {
        guard let sampleRate = metadata.sampleRate, sampleRate > 0 else { return "—" }
        return sampleRate >= 1_000
            ? String(format: "%.1f kHz", sampleRate / 1_000)
            : String(format: "%.0f Hz", sampleRate)
    }

    public var channelDisplay: String {
        guard let channels = metadata.channelCount else { return "—" }
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        default: return "\(channels) channels"
        }
    }

    public static func == (lhs: AudioFile, rhs: AudioFile) -> Bool {
        lhs.id == rhs.id
            && lhs.originalMetadata == rhs.originalMetadata
            && lhs.metadata == rhs.metadata
            && lhs.pendingChanges == rhs.pendingChanges
            && lhs.errorMessage == rhs.errorMessage
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
