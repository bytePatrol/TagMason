@preconcurrency import AVFoundation
import Foundation
import OSLog
import TagMasonCore

@MainActor
@Observable
final class AudioPlaybackController {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "TagMason",
        category: "Playback"
    )

    private let player = AVPlayer()
    private var timer: Timer?
    private(set) var loadedURL: URL?
    private(set) var isPlaying = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var errorMessage: String?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTime() }
        }
    }

    func load(_ file: AudioFile?) {
        guard loadedURL != file?.url else {
            if let duration = file?.metadata.duration { self.duration = duration }
            return
        }
        player.pause()
        isPlaying = false
        elapsed = 0
        errorMessage = nil
        loadedURL = file?.url
        duration = file?.metadata.duration ?? 0
        player.replaceCurrentItem(with: file.map { AVPlayerItem(url: $0.url) })
    }

    func toggle() {
        guard player.currentItem != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0, elapsed >= duration - 0.1 {
                player.seek(to: .zero)
                elapsed = 0
            }
            player.play()
            isPlaying = true
            Self.logger.debug("Started audio preview")
        }
    }

    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        let bounded = min(max(0, seconds), max(duration, seconds))
        player.seek(to: CMTime(seconds: bounded, preferredTimescale: 600))
        elapsed = bounded
    }

    func stop() {
        player.pause()
        player.seek(to: .zero)
        isPlaying = false
        elapsed = 0
    }

    private func refreshTime() {
        guard let item = player.currentItem else { return }
        let seconds = player.currentTime().seconds
        if seconds.isFinite { elapsed = max(0, seconds) }
        let itemDuration = item.duration.seconds
        if itemDuration.isFinite, itemDuration > 0 { duration = itemDuration }

        if item.status == .failed {
            isPlaying = false
            errorMessage = item.error?.localizedDescription ?? "Audio preview failed."
        } else if isPlaying, duration > 0, elapsed >= duration - 0.05 {
            isPlaying = false
        }
    }
}
