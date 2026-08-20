import Foundation
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }
    var label: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor
@Observable
final class AppPreferences {
    static let shared = AppPreferences()

    private enum Key {
        static let recurseFolders = "general.recurseFolders"
        static let rememberLastFolder = "general.rememberLastFolder"
        static let confirmDestructiveOperations = "general.confirmDestructiveOperations"
        static let showHiddenFiles = "general.showHiddenFiles"
        static let appearance = "appearance.style"
        static let inspectorVisible = "library.inspectorVisible"
        static let lastFolderPath = "library.lastFolderPath"
        static let trackPadding = "tags.trackPadding"
        static let replacementCharacter = "filename.replacementCharacter"
        static let folderAccessBookmarks = "security.folderAccessBookmarks"
    }

    private let defaults: UserDefaults

    var recurseFolders: Bool { didSet { defaults.set(recurseFolders, forKey: Key.recurseFolders) } }
    var rememberLastFolder: Bool { didSet { defaults.set(rememberLastFolder, forKey: Key.rememberLastFolder) } }
    var confirmDestructiveOperations: Bool { didSet { defaults.set(confirmDestructiveOperations, forKey: Key.confirmDestructiveOperations) } }
    var showHiddenFiles: Bool { didSet { defaults.set(showHiddenFiles, forKey: Key.showHiddenFiles) } }
    var appearance: AppAppearance { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
    var inspectorVisible: Bool { didSet { defaults.set(inspectorVisible, forKey: Key.inspectorVisible) } }
    var lastFolderPath: String { didSet { defaults.set(lastFolderPath, forKey: Key.lastFolderPath) } }
    var trackPadding: Int { didSet { defaults.set(trackPadding, forKey: Key.trackPadding) } }
    var replacementCharacter: String { didSet { defaults.set(replacementCharacter, forKey: Key.replacementCharacter) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.recurseFolders: true,
            Key.rememberLastFolder: true,
            Key.confirmDestructiveOperations: true,
            Key.showHiddenFiles: false,
            Key.appearance: AppAppearance.system.rawValue,
            Key.inspectorVisible: true,
            Key.lastFolderPath: "",
            Key.trackPadding: 2,
            Key.replacementCharacter: "-"
        ])
        recurseFolders = defaults.bool(forKey: Key.recurseFolders)
        rememberLastFolder = defaults.bool(forKey: Key.rememberLastFolder)
        confirmDestructiveOperations = defaults.bool(forKey: Key.confirmDestructiveOperations)
        showHiddenFiles = defaults.bool(forKey: Key.showHiddenFiles)
        appearance = AppAppearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .system
        inspectorVisible = defaults.bool(forKey: Key.inspectorVisible)
        lastFolderPath = defaults.string(forKey: Key.lastFolderPath) ?? ""
        trackPadding = min(6, max(1, defaults.integer(forKey: Key.trackPadding)))
        replacementCharacter = defaults.string(forKey: Key.replacementCharacter) ?? "-"
    }

    var lastFolderURL: URL? {
        guard rememberLastFolder, !lastFolderPath.isEmpty else { return nil }
        return URL(fileURLWithPath: lastFolderPath, isDirectory: true)
    }

    func remember(directory: URL) {
        guard rememberLastFolder else { return }
        lastFolderPath = directory.standardizedFileURL.path
    }

    func restoredFolderAccessURLs() -> [URL] {
        let bookmarks = defaults.array(forKey: Key.folderAccessBookmarks) as? [Data] ?? []
        var validBookmarks: [Data] = []
        var urls: [URL] = []

        for bookmark in bookmarks {
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else { continue }

            if isStale,
               let refreshed = try? url.bookmarkData(
                   options: .withSecurityScope,
                   includingResourceValuesForKeys: nil,
                   relativeTo: nil
               ) {
                validBookmarks.append(refreshed)
            } else if !isStale {
                validBookmarks.append(bookmark)
            }
            urls.append(url.standardizedFileURL)
        }

        if validBookmarks.count != bookmarks.count || validBookmarks != bookmarks {
            defaults.set(validBookmarks, forKey: Key.folderAccessBookmarks)
        }
        return urls
    }

    func rememberFolderAccess(to url: URL) throws {
        let standardized = url.standardizedFileURL
        var bookmarks = defaults.array(forKey: Key.folderAccessBookmarks) as? [Data] ?? []
        let existingURLs = restoredFolderAccessURLs()
        guard !existingURLs.contains(standardized) else { return }

        let bookmark = try standardized.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        bookmarks = defaults.array(forKey: Key.folderAccessBookmarks) as? [Data] ?? []
        bookmarks.append(bookmark)
        defaults.set(bookmarks, forKey: Key.folderAccessBookmarks)
    }

    func restoreGeneralDefaults() {
        recurseFolders = true
        rememberLastFolder = true
        confirmDestructiveOperations = true
        showHiddenFiles = false
    }
}
