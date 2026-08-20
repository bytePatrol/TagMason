import Foundation

public protocol AudioMetadataWriting: Sendable {
    func write(metadata: AudioMetadata, changes: PendingChanges, to url: URL) async throws
}

public enum MetadataWriteError: LocalizedError, Sendable, Equatable {
    case unsupportedFile
    case sourceMissing
    case permissionDenied
    case invalidMP3
    case invalidMP4(String)
    case unsupportedMP4Feature(String)
    case mediaPayloadChanged
    case unsupportedID3Version(Int)
    case unsupportedTagFeature(String)
    case malformedTag(String)
    case valueOutOfRange(String)
    case validationFailed(String)
    case replacementFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFile: "Only MP3 and MP4 files can be written."
        case .sourceMissing: "The source file no longer exists."
        case .permissionDenied: "The file is not writable."
        case .invalidMP3: "The file does not contain a recognizable MPEG audio stream."
        case .invalidMP4(let reason): "The MP4 container is invalid: \(reason)"
        case .unsupportedMP4Feature(let feature): "This MP4 uses \(feature), which cannot yet be rewritten safely."
        case .mediaPayloadChanged: "The updated file was rejected because its encoded audio or video payload changed."
        case .unsupportedID3Version(let version): "ID3v2.\(version) writing is not supported."
        case .unsupportedTagFeature(let feature): "This tag uses \(feature), which cannot yet be rewritten safely."
        case .malformedTag(let reason): "The ID3 tag is malformed: \(reason)"
        case .valueOutOfRange(let field): "The value for \(field) is outside the supported range."
        case .validationFailed(let reason): "The updated file failed validation: \(reason)"
        case .replacementFailed(let reason): "The original file could not be replaced: \(reason)"
        }
    }
}

public struct SafeMediaMetadataWriter: AudioMetadataWriting {
    private let mp3 = SafeMP3MetadataWriter()
    private let mp4 = SafeMP4MetadataWriter()

    public init() {}

    public func write(metadata: AudioMetadata, changes: PendingChanges, to url: URL) async throws {
        switch SupportedMediaFormat(url: url) {
        case .mp3: try await mp3.write(metadata: metadata, changes: changes, to: url)
        case .mp4: try await mp4.write(metadata: metadata, changes: changes, to: url)
        case nil: throw MetadataWriteError.unsupportedFile
        }
    }
}
