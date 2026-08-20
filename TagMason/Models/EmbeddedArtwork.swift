import Foundation
import ImageIO

public enum ArtworkFormat: String, Sendable, Equatable, Hashable {
    case jpeg
    case png

    public var mimeType: String {
        switch self {
        case .jpeg: "image/jpeg"
        case .png: "image/png"
        }
    }

    public var filenameExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        }
    }

    public var displayName: String { rawValue.uppercased() }
}

public struct EmbeddedArtwork: Sendable, Equatable, Hashable {
    public let data: Data
    public let format: ArtworkFormat
    public let pictureType: UInt8
    public let pixelWidth: Int?
    public let pixelHeight: Int?

    public init(
        data: Data,
        format: ArtworkFormat,
        pictureType: UInt8 = 0x03,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.data = data
        self.format = format
        self.pictureType = pictureType
        let dimensions = pixelWidth == nil || pixelHeight == nil ? Self.dimensions(of: data) : nil
        self.pixelWidth = pixelWidth ?? dimensions?.width
        self.pixelHeight = pixelHeight ?? dimensions?.height
    }

    public static func imported(from data: Data) throws -> EmbeddedArtwork {
        guard data.count <= 50 * 1_024 * 1_024 else { throw ArtworkError.tooLarge }
        let format: ArtworkFormat
        if data.starts(with: [0xFF, 0xD8, 0xFF]) {
            format = .jpeg
        } else if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            format = .png
        } else {
            throw ArtworkError.unsupportedFormat
        }
        guard let dimensions = dimensions(of: data), dimensions.width > 0, dimensions.height > 0 else {
            throw ArtworkError.invalidImage
        }
        return EmbeddedArtwork(
            data: data,
            format: format,
            pixelWidth: dimensions.width,
            pixelHeight: dimensions.height
        )
    }

    public var dimensionsDisplay: String {
        guard let pixelWidth, let pixelHeight else { return "Unknown dimensions" }
        return "\(pixelWidth) × \(pixelHeight) px"
    }

    public var byteCountDisplay: String {
        ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    }

    private static func dimensions(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }
        return (width.intValue, height.intValue)
    }
}

public enum ArtworkError: LocalizedError, Sendable, Equatable {
    case unsupportedFormat
    case invalidImage
    case tooLarge
    case noArtwork

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "Artwork must be a JPEG or PNG image."
        case .invalidImage: "The selected file is not a readable image."
        case .tooLarge: "Artwork must be 50 MB or smaller."
        case .noArtwork: "The selection does not have shared artwork for this operation."
        }
    }
}
