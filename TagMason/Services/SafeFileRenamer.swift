import Foundation
import OSLog

public struct FileRenameOperation: Sendable, Equatable, Hashable {
    public let source: URL
    public let destination: URL

    public init(source: URL, destination: URL) {
        self.source = source.standardizedFileURL
        self.destination = destination.standardizedFileURL
    }

    public var isChange: Bool { source.path != destination.path }
}

public struct FileRenamePreview: Sendable, Equatable, Identifiable {
    public let operation: FileRenameOperation
    public let issue: String?

    public var id: URL { operation.source }
    public var canApply: Bool { issue == nil }

    public init(operation: FileRenameOperation, issue: String?) {
        self.operation = operation
        self.issue = issue
    }
}

public enum FileRenameError: LocalizedError, Sendable, Equatable {
    case invalidPlan(String)
    case sourceMissing(String)
    case operationFailed(String)
    case rollbackFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPlan(let reason): "The files cannot be renamed: \(reason)"
        case .sourceMissing(let filename): "The source file is missing: \(filename)"
        case .operationFailed(let reason): "Renaming failed: \(reason)"
        case .rollbackFailed(let reason): "Renaming failed and rollback was incomplete: \(reason)"
        }
    }
}

public enum FileRenamePlanner {
    public static func preview(_ operations: [FileRenameOperation]) -> [FileRenamePreview] {
        let sources = Set(operations.map { normalized($0.source) })
        let destinations = Dictionary(grouping: operations, by: { normalized($0.destination) })

        return operations.map { operation in
            let source = operation.source
            let destination = operation.destination
            let filename = destination.lastPathComponent
            let issue: String?

            if !operation.isChange {
                issue = nil
            } else if source.deletingLastPathComponent().standardizedFileURL
                != destination.deletingLastPathComponent().standardizedFileURL {
                issue = "Renames must remain in the original folder."
            } else if destination.pathExtension.lowercased() != source.pathExtension.lowercased()
                        || !SupportedMediaFormat.supports(destination) {
                issue = "The destination must keep the original .\(source.pathExtension.lowercased()) extension."
            } else if let invalidReason = invalidFilenameReason(filename) {
                issue = invalidReason
            } else if destinations[normalized(destination), default: []].count > 1 {
                issue = "More than one selected file would be named \(filename)."
            } else if FileManager.default.fileExists(atPath: destination.path),
                      !sources.contains(normalized(destination)) {
                issue = "A file named \(filename) already exists."
            } else {
                issue = nil
            }
            return FileRenamePreview(operation: operation, issue: issue)
        }
    }

    private static func invalidFilenameReason(_ filename: String) -> String? {
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        if stem.isEmpty || stem == "." || stem == ".." { return "The filename is empty or reserved." }
        if filename.contains("/") || filename.contains(":") || filename.contains("\0") {
            return "The filename contains an unsupported character (/ : or NUL)."
        }
        if filename.lengthOfBytes(using: .utf8) > 255 { return "The filename exceeds 255 UTF-8 bytes." }
        return nil
    }

    fileprivate static func normalized(_ url: URL) -> String {
        url.standardizedFileURL.path.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

public struct SafeFileRenamer: Sendable {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "TagMason",
        category: "Rename"
    )

    public init() {}

    public func rename(_ operations: [FileRenameOperation]) async throws {
        try await Task.detached(priority: .utility) {
            try Self.renameSynchronously(operations)
        }.value
    }

    static func renameSynchronously(_ operations: [FileRenameOperation]) throws {
        let changes = operations.filter(\.isChange)
        guard !changes.isEmpty else { return }
        let preview = FileRenamePlanner.preview(changes)
        let issues = preview.compactMap(\.issue)
        guard issues.isEmpty else { throw FileRenameError.invalidPlan(issues.joined(separator: " ")) }

        for operation in changes where !FileManager.default.fileExists(atPath: operation.source.path) {
            throw FileRenameError.sourceMissing(operation.source.lastPathComponent)
        }

        let manager = FileManager.default
        var staged: [(operation: FileRenameOperation, temporary: URL)] = []
        do {
            for operation in changes {
                let temporary = uniqueTemporaryURL(nextTo: operation.source, manager: manager)
                try manager.moveItem(at: operation.source, to: temporary)
                staged.append((operation, temporary))
            }
        } catch {
            let rollbackErrors = rollbackStaged(staged, manager: manager)
            if !rollbackErrors.isEmpty {
                throw FileRenameError.rollbackFailed(rollbackErrors.joined(separator: " "))
            }
            throw FileRenameError.operationFailed(error.localizedDescription)
        }

        var finalized: [(operation: FileRenameOperation, temporary: URL)] = []
        do {
            for item in staged {
                try manager.moveItem(at: item.temporary, to: item.operation.destination)
                finalized.append(item)
            }
            logger.info("Safely renamed \(changes.count) media file(s)")
        } catch {
            var rollbackErrors: [String] = []

            for item in finalized.reversed() {
                do {
                    try manager.moveItem(at: item.operation.destination, to: item.temporary)
                } catch {
                    rollbackErrors.append("\(item.operation.destination.lastPathComponent): \(error.localizedDescription)")
                }
            }
            for item in staged.reversed() {
                guard manager.fileExists(atPath: item.temporary.path) else { continue }
                do {
                    try manager.moveItem(at: item.temporary, to: item.operation.source)
                } catch {
                    rollbackErrors.append("\(item.operation.source.lastPathComponent): \(error.localizedDescription)")
                }
            }

            if !rollbackErrors.isEmpty {
                throw FileRenameError.rollbackFailed(rollbackErrors.joined(separator: " "))
            }
            throw FileRenameError.operationFailed(error.localizedDescription)
        }
    }

    private static func uniqueTemporaryURL(nextTo source: URL, manager: FileManager) -> URL {
        var candidate: URL
        repeat {
            candidate = source.deletingLastPathComponent()
                .appendingPathComponent(".tagmason-rename-\(UUID().uuidString).tmp")
        } while manager.fileExists(atPath: candidate.path)
        return candidate
    }

    private static func rollbackStaged(
        _ staged: [(operation: FileRenameOperation, temporary: URL)],
        manager: FileManager
    ) -> [String] {
        var errors: [String] = []
        for item in staged.reversed() {
            do {
                try manager.moveItem(at: item.temporary, to: item.operation.source)
            } catch {
                errors.append("\(item.operation.source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return errors
    }
}
