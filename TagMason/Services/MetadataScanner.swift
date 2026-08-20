import Foundation

public struct MetadataScanResult: Sendable {
    public let url: URL
    public let result: Result<AudioFile, ErrorEnvelope>
}

public struct ErrorEnvelope: Error, Sendable, Equatable {
    public let message: String

    public init(_ error: any Error) {
        message = error.localizedDescription
    }
}

public struct MetadataScanner: Sendable {
    public let provider: any AudioMetadataProviding
    public let maximumConcurrentReads: Int

    public init(provider: any AudioMetadataProviding, maximumConcurrentReads: Int = 6) {
        self.provider = provider
        self.maximumConcurrentReads = max(1, maximumConcurrentReads)
    }

    public func scan(_ urls: [URL]) -> AsyncStream<MetadataScanResult> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                await withTaskGroup(of: MetadataScanResult.self) { group in
                    var iterator = urls.makeIterator()

                    func addNext() {
                        guard !Task.isCancelled, let url = iterator.next() else { return }
                        group.addTask {
                            do {
                                let metadata = try await provider.readMetadata(from: url)
                                return MetadataScanResult(url: url, result: .success(AudioFile(url: url, metadata: metadata)))
                            } catch {
                                return MetadataScanResult(url: url, result: .failure(ErrorEnvelope(error)))
                            }
                        }
                    }

                    for _ in 0..<min(maximumConcurrentReads, urls.count) {
                        addNext()
                    }

                    while let result = await group.next() {
                        guard !Task.isCancelled else {
                            group.cancelAll()
                            break
                        }
                        continuation.yield(result)
                        addNext()
                    }
                }
                continuation.finish()
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
}
