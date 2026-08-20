import Foundation
import OSLog

/// Discovers every media container TagMason can read and write. The historical
/// type name remains source-compatible with 1.0 integrations.
public struct MP3DiscoveryService: Sendable {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TagMason", category: "FileLoading")

    public init() {}

    public func discoverMP3s(
        at roots: [URL],
        recursively: Bool = true,
        includeHiddenFiles: Bool = false
    ) async -> [URL] {
        await discoverMediaFiles(
            at: roots,
            recursively: recursively,
            includeHiddenFiles: includeHiddenFiles
        ).filter { SupportedMediaFormat(url: $0) == .mp3 }
    }

    public func discoverMediaFiles(
        at roots: [URL],
        recursively: Bool = true,
        includeHiddenFiles: Bool = false
    ) async -> [URL] {
        let discoveryTask = Task.detached(priority: .utility) {
            var discovered = Set<URL>()
            let fileManager = FileManager.default

            for root in roots where !Task.isCancelled {
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory) else { continue }

                if !isDirectory.boolValue {
                    if SupportedMediaFormat.supports(root) {
                        discovered.insert(root.standardizedFileURL)
                    }
                    continue
                }

                if recursively {
                    let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey]
                    var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
                    if !includeHiddenFiles { options.insert(.skipsHiddenFiles) }
                    let enumerator = fileManager.enumerator(
                        at: root,
                        includingPropertiesForKeys: keys,
                        options: options
                    )

                    while let candidate = enumerator?.nextObject() as? URL, !Task.isCancelled {
                        guard SupportedMediaFormat.supports(candidate) else { continue }
                        let values = try? candidate.resourceValues(forKeys: Set(keys))
                        if values?.isRegularFile == true,
                           includeHiddenFiles || values?.isHidden != true {
                            discovered.insert(candidate.standardizedFileURL)
                        }
                    }
                } else if let children = try? fileManager.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: includeHiddenFiles ? [] : [.skipsHiddenFiles]
                ) {
                    for candidate in children where SupportedMediaFormat.supports(candidate) {
                        if (try? candidate.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                            discovered.insert(candidate.standardizedFileURL)
                        }
                    }
                }
            }

            Self.logger.info("Discovered \(discovered.count) supported media files")
            return discovered.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return await discoveryTask.value
    }
}
