import Foundation

public enum SupportedMediaFormat: String, CaseIterable, Sendable, Hashable {
    case mp3
    case mp4

    public init?(url: URL) {
        self.init(rawValue: url.pathExtension.lowercased())
    }

    public static let filenameExtensions = Set(allCases.map(\.rawValue))

    public static func supports(_ url: URL) -> Bool {
        SupportedMediaFormat(url: url) != nil
    }

    public var displayName: String { rawValue.uppercased() }
}
