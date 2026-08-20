import Foundation

public protocol AudioMetadataProviding: Sendable {
    func readMetadata(from url: URL) async throws -> AudioMetadata
}

public enum AudioMetadataError: LocalizedError {
    case unsupportedFile(URL)
    case unreadableMetadata(URL)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFile(let url):
            return "\(url.lastPathComponent) is not a supported MP3 or MP4 file."
        case .unreadableMetadata(let url):
            return "\(url.lastPathComponent) does not contain readable media metadata."
        }
    }
}

public struct MediaMetadataProvider: AudioMetadataProviding {
    private let mp3 = MP3MetadataProvider()
    private let mp4 = MP4MetadataProvider()

    public init() {}

    public func readMetadata(from url: URL) async throws -> AudioMetadata {
        switch SupportedMediaFormat(url: url) {
        case .mp3: try await mp3.readMetadata(from: url)
        case .mp4: try await mp4.readMetadata(from: url)
        case nil: throw AudioMetadataError.unsupportedFile(url)
        }
    }
}
