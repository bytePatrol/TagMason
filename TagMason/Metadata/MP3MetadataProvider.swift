import AVFoundation
import Foundation

public struct MP3MetadataProvider: AudioMetadataProviding {
    public init() {}

    public func readMetadata(from url: URL) async throws -> AudioMetadata {
        guard url.pathExtension.lowercased() == "mp3" else {
            throw AudioMetadataError.unsupportedFile(url)
        }

        var metadata = try await Task.detached(priority: .utility) {
            try ID3MetadataReader().read(from: url)
        }.value

        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration).seconds,
           duration.isFinite,
           duration > 0 {
            metadata.duration = duration
        }

        if let tracks = try? await asset.loadTracks(withMediaType: .audio),
           let audioTrack = tracks.first,
           let bitsPerSecond = try? await audioTrack.load(.estimatedDataRate),
           bitsPerSecond > 0 {
            metadata.bitrate = Int((Double(bitsPerSecond) / 1_000).rounded())
        }

        let audioProperties = await Task.detached(priority: .utility) { () -> (Double, Int)? in
            guard let audioFile = try? AVAudioFile(forReading: url) else { return nil }
            return (audioFile.processingFormat.sampleRate, Int(audioFile.processingFormat.channelCount))
        }.value
        if let audioProperties {
            metadata.sampleRate = audioProperties.0
            metadata.channelCount = audioProperties.1
        }

        // ID3v2.4 TDRC may contain a full ISO-8601 date. ID3TagEditor currently
        // handles year-only TDRC values, so use AVFoundation's normalized value
        // as a read-only fallback for standards-compliant full dates.
        if metadata.year == nil,
           let commonMetadata = try? await asset.load(.commonMetadata) {
            let dateItems = AVMetadataItem.metadataItems(
                from: commonMetadata,
                filteredByIdentifier: .commonIdentifierCreationDate
            )
            for item in dateItems {
                guard let value = try? await item.load(.stringValue),
                      let year = Self.leadingYear(in: value) else { continue }
                metadata.year = year
                break
            }
        }

        return metadata
    }

    private static func leadingYear(in value: String) -> Int? {
        let prefix = value.prefix(4)
        guard prefix.count == 4, prefix.allSatisfy(\.isNumber) else { return nil }
        return Int(prefix)
    }
}
