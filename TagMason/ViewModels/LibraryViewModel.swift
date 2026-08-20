import AppKit
import Foundation
import OSLog
import TagMasonCore
import UniformTypeIdentifiers

struct ImportFailure: Identifiable, Sendable, Equatable {
    let id = UUID()
    let url: URL
    let reason: String
}

enum AggregatedMetadataValue: Equatable {
    case unavailable
    case value(String)
    case multiple
}

enum AggregatedArtwork: Equatable {
    case unavailable
    case none
    case shared(EmbeddedArtwork, count: Int)
    case multiple
}

@MainActor
@Observable
final class LibraryViewModel {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TagMason", category: "UI")
    private let discoveryService: MP3DiscoveryService
    private let scanner: MetadataScanner
    private let writer: any AudioMetadataWriting
    private let renamer: SafeFileRenamer
    private let preferences: AppPreferences
    private var importTask: Task<Void, Never>?
    private var currentImportID: UUID?
    private var securityScopedRoots = Set<URL>()
    weak var undoManager: UndoManager?

    var files: [AudioFile] = []
    var selection = Set<AudioFile.ID>()
    var failures: [ImportFailure] = []
    var isImporting = false
    var isSaving = false
    var isRenaming = false
    var isDropTargeted = false
    var discoveredCount = 0
    var processedCount = 0
    var saveTotalCount = 0
    var savedCount = 0
    var statusMessage = "Ready"

    init(
        discoveryService: MP3DiscoveryService = MP3DiscoveryService(),
        scanner: MetadataScanner = MetadataScanner(provider: MediaMetadataProvider()),
        writer: any AudioMetadataWriting = SafeMediaMetadataWriter(),
        renamer: SafeFileRenamer = SafeFileRenamer(),
        preferences: AppPreferences = AppPreferences()
    ) {
        self.discoveryService = discoveryService
        self.scanner = scanner
        self.writer = writer
        self.renamer = renamer
        self.preferences = preferences
        restoreSavedFolderAccess()
    }

    var selectedCount: Int { selection.count }
    var dirtyCount: Int { files.count(where: \.isDirty) }
    var hasUnsavedChanges: Bool { dirtyCount > 0 }
    var selectedDirtyCount: Int { files.count { selection.contains($0.id) && $0.isDirty } }
    var singleSelectedFile: AudioFile? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return files.first { $0.id == id }
    }

    func connectUndoManager(_ manager: UndoManager?) {
        undoManager = manager
    }

    func aggregatedValue(for field: MetadataField) -> AggregatedMetadataValue {
        let selected = files.filter { selection.contains($0.id) }
        guard let first = selected.first else { return .unavailable }
        let value = first.metadata.value(for: field)
        return selected.dropFirst().allSatisfy { $0.metadata.value(for: field) == value }
            ? .value(value)
            : .multiple
    }

    func selectionHasPendingChange(for field: MetadataField) -> Bool {
        files.contains {
            selection.contains($0.id) && $0.pendingChanges.touchedFields.contains(field)
        }
    }

    var aggregatedArtwork: AggregatedArtwork {
        let selected = files.filter { selection.contains($0.id) }
        guard let first = selected.first else { return .unavailable }
        guard selected.dropFirst().allSatisfy({ $0.metadata.artworks == first.metadata.artworks }) else {
            return .multiple
        }
        guard let artwork = first.metadata.primaryArtwork else { return .none }
        return .shared(artwork, count: first.metadata.artworks.count)
    }

    var selectionHasPendingArtworkChange: Bool {
        files.contains { selection.contains($0.id) && $0.isArtworkDirty }
    }

    @discardableResult
    func apply(value: String, to field: MetadataField) -> Bool {
        apply(value: value, to: field, fileIDs: selection)
    }

    @discardableResult
    func apply(value: String, to field: MetadataField, fileIDs: Set<AudioFile.ID>) -> Bool {
        guard !isSaving, !isRenaming, !fileIDs.isEmpty, !value.isEmpty else { return false }
        if field.isNumeric {
            let range = field == .bpm ? 1...999 : (field == .year ? 1...9_999 : 0...9_999)
            guard let number = Int(value), range.contains(number) else {
                statusMessage = "\(field.label) must be a number from \(range.lowerBound) to \(range.upperBound)"
                return false
            }
        }
        apply(.set(value), to: field, fileIDs: fileIDs, actionName: "Change \(field.label)")
        return true
    }

    func removeValue(for field: MetadataField) {
        guard !isSaving, !isRenaming, !selection.isEmpty else { return }
        apply(.remove, to: field, fileIDs: selection, actionName: "Clear \(field.label)")
    }

    func showArtworkPanel() {
        guard !isSaving, !isRenaming, !selection.isEmpty else { return }
        let targetIDs = selection
        let panel = NSOpenPanel()
        panel.title = "Choose Album Artwork"
        panel.prompt = "Use Artwork"
        panel.allowedContentTypes = [.jpeg, .png]
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await replaceArtwork(withContentsOf: url, fileIDs: targetIDs) }
    }

    func replaceArtwork(withContentsOf url: URL, fileIDs: Set<AudioFile.ID>? = nil) async {
        let targetIDs = fileIDs ?? selection
        guard !isSaving, !isRenaming, !targetIDs.isEmpty else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let artwork = try await Task.detached(priority: .utility) {
                try EmbeddedArtwork.imported(from: Data(contentsOf: url, options: .mappedIfSafe))
            }.value
            applyArtwork(.replace(artwork), to: targetIDs, actionName: "Replace Artwork")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func replaceArtwork(with data: Data, fileIDs: Set<AudioFile.ID>? = nil) {
        let targetIDs = fileIDs ?? selection
        guard !isSaving, !isRenaming, !targetIDs.isEmpty else { return }
        do {
            let artwork = try EmbeddedArtwork.imported(from: data)
            applyArtwork(.replace(artwork), to: targetIDs, actionName: "Replace Artwork")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func removeArtwork() {
        guard !isSaving, !isRenaming, !selection.isEmpty else { return }
        applyArtwork(.remove, to: selection, actionName: "Remove Artwork")
    }

    func copyArtwork() {
        guard case .shared(let artwork, _) = aggregatedArtwork,
              let image = NSImage(data: artwork.data) else {
            statusMessage = ArtworkError.noArtwork.localizedDescription
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        _ = pasteboard.writeObjects([image])
        let type = artwork.format == .png
            ? NSPasteboard.PasteboardType.png
            : NSPasteboard.PasteboardType("public.jpeg")
        pasteboard.setData(artwork.data, forType: type)
        statusMessage = "Copied artwork"
    }

    func pasteArtwork() {
        let pasteboard = NSPasteboard.general
        if let data = pasteboard.data(forType: .png)
            ?? pasteboard.data(forType: NSPasteboard.PasteboardType("public.jpeg")) {
            replaceArtwork(with: data)
            return
        }
        if let data = pasteboard.data(forType: .tiff),
           let representation = NSBitmapImageRep(data: data),
           let png = representation.representation(using: .png, properties: [:]) {
            replaceArtwork(with: png)
            return
        }
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], let url = urls.first {
            Task { await replaceArtwork(withContentsOf: url) }
            return
        }
        statusMessage = "The clipboard does not contain JPEG or PNG artwork"
    }

    func exportArtwork() {
        guard case .shared(let artwork, _) = aggregatedArtwork else {
            statusMessage = ArtworkError.noArtwork.localizedDescription
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export Album Artwork"
        panel.nameFieldStringValue = "cover.\(artwork.format.filenameExtension)"
        panel.allowedContentTypes = [artwork.format == .png ? .png : .jpeg]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try artwork.data.write(to: url, options: .atomic)
            statusMessage = "Exported artwork"
        } catch {
            statusMessage = "Artwork export failed: \(error.localizedDescription)"
        }
    }

    func showFilesPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add MP3 or MP4 Files"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.mp3, .mpeg4Movie]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = preferences.showHiddenFiles
        panel.directoryURL = preferences.lastFolderURL

        if panel.runModal() == .OK {
            if let directory = panel.urls.first?.deletingLastPathComponent() {
                preferences.remember(directory: directory)
            }
            importURLs(panel.urls)
        }
    }

    func importCommandLineFiles() {
        let urls = ProcessInfo.processInfo.arguments.dropFirst().compactMap { argument -> URL? in
            let url = URL(fileURLWithPath: argument)
            return SupportedMediaFormat.supports(url) ? url : nil
        }
        if !urls.isEmpty { importURLs(urls) }
    }

    func showFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Folder"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.showsHiddenFiles = preferences.showHiddenFiles
        panel.directoryURL = preferences.lastFolderURL

        if panel.runModal() == .OK {
            if let directory = panel.urls.first { preferences.remember(directory: directory) }
            importURLs(panel.urls)
        }
    }

    func importURLs(_ urls: [URL]) {
        guard !urls.isEmpty, !isRenaming else { return }
        retainSecurityScope(for: urls)
        importTask?.cancel()
        let importID = UUID()
        currentImportID = importID

        let existingURLs = Set(files.map(\.id))
        let failureStartCount = failures.count
        isImporting = true
        discoveredCount = 0
        processedCount = 0
        statusMessage = "Discovering media files…"

        importTask = Task { [weak self] in
            guard let self else { return }
            let discovered = await discoveryService.discoverMediaFiles(
                at: urls,
                recursively: preferences.recurseFolders,
                includeHiddenFiles: preferences.showHiddenFiles
            )
                .filter { !existingURLs.contains($0.standardizedFileURL) }

            guard !Task.isCancelled, currentImportID == importID else {
                finishCancelledImport(ifCurrent: importID)
                return
            }

            discoveredCount = discovered.count
            if discovered.isEmpty {
                currentImportID = nil
                isImporting = false
                statusMessage = "No new MP3 or MP4 files found"
                return
            }

            statusMessage = "Reading metadata… 0 / \(discovered.count)"
            for await scanResult in scanner.scan(discovered) {
                guard !Task.isCancelled, currentImportID == importID else {
                    finishCancelledImport(ifCurrent: importID)
                    return
                }

                processedCount += 1
                switch scanResult.result {
                case .success(let file):
                    files.append(file)
                case .failure(let error):
                    failures.append(ImportFailure(url: scanResult.url, reason: error.message))
                    Self.logger.error("Metadata read failed: \(error.message, privacy: .public)")
                }
                statusMessage = "Reading metadata… \(processedCount) / \(discoveredCount)"
            }

            files.sort { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
            guard currentImportID == importID else { return }
            currentImportID = nil
            isImporting = false
            let newFailureCount = failures.count - failureStartCount
            statusMessage = newFailureCount == 0
                ? "Import complete"
                : "Import complete with \(newFailureCount) error(s)"
        }
    }

    func cancelImport() {
        importTask?.cancel()
        currentImportID = nil
        isImporting = false
        statusMessage = "Import cancelled"
    }

    func clearLibrary() {
        guard !isRenaming else { return }
        guard confirmDiscardIfNeeded(files.filter(\.isDirty).count) else { return }
        cancelImport()
        files.removeAll()
        selection.removeAll()
        failures.removeAll()
        discoveredCount = 0
        processedCount = 0
        releaseSecurityScopes()
        statusMessage = "Ready"
    }

    func removeSelected() {
        guard !selection.isEmpty, !isRenaming else { return }
        let dirtySelection = files.count { selection.contains($0.id) && $0.isDirty }
        guard confirmDiscardIfNeeded(dirtySelection) else { return }
        files.removeAll { selection.contains($0.id) }
        selection.removeAll()
        statusMessage = "Removed selected files from the list"
    }

    func revealInFinder(_ ids: Set<AudioFile.ID>? = nil) {
        let targets = ids ?? selection
        let urls = files.filter { targets.contains($0.id) }.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPaths(_ ids: Set<AudioFile.ID>? = nil) {
        let targets = ids ?? selection
        let paths = files.filter { targets.contains($0.id) }.map(\.url.path)
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
        statusMessage = "Copied \(paths.count) file path(s)"
    }

    func clearFailures() {
        failures.removeAll()
        statusMessage = "Cleared error summary"
    }

    func revertSelection() {
        guard !isRenaming else { return }
        let targetIDs = selection.isEmpty
            ? Set(files.filter(\.isDirty).map(\.id))
            : Set(files.filter { selection.contains($0.id) && $0.isDirty }.map(\.id))
        guard !targetIDs.isEmpty else { return }
        let before = snapshots(for: targetIDs)
        for index in files.indices where targetIDs.contains(files[index].id) {
            files[index].revert()
        }
        registerUndo(restoring: before, actionName: "Revert Changes")
        statusMessage = "Reverted pending changes"
    }

    func save() async {
        let selectedDirty = Set(files.filter { selection.contains($0.id) && $0.isDirty }.map(\.id))
        await saveFiles(withIDs: selectedDirty.isEmpty ? Set(files.filter(\.isDirty).map(\.id)) : selectedDirty)
    }

    func saveAll() async {
        await saveFiles(withIDs: Set(files.filter(\.isDirty).map(\.id)))
    }

    func applyMetadataPlan(_ plan: [PlannedMetadataEdit], actionName: String) {
        guard !isSaving, !isRenaming, !plan.isEmpty else { return }
        let editsByURL = Dictionary(uniqueKeysWithValues: plan.map { ($0.id, $0.values) })
        let targetIDs = Set(editsByURL.keys)
        let before = snapshots(for: targetIDs)

        for index in files.indices {
            guard let values = editsByURL[files[index].id] else { continue }
            for (field, value) in values {
                let edit: MetadataEdit = value.isEmpty ? .remove : .set(value)
                files[index].apply(edit, to: field)
            }
        }

        guard snapshots(for: targetIDs) != before else {
            statusMessage = "No changes to apply"
            return
        }
        registerUndo(restoring: before, actionName: actionName)
        statusMessage = "\(actionName) for \(before.count) file(s)"
    }

    func applyCatalogMetadata(
        proposals: [CatalogMetadataProposal],
        options: CatalogMetadataApplicationOptions
    ) {
        guard !isSaving, !isRenaming, !proposals.isEmpty else { return }
        let updates = CatalogMetadataApplicationPlanner.plan(
            files: files,
            proposals: proposals,
            options: options
        )
        let updatesByID = Dictionary(uniqueKeysWithValues: updates.map { ($0.id, $0) })
        let targetIDs = Set(updatesByID.keys)
        let before = snapshots(for: targetIDs)

        for index in files.indices {
            guard let update = updatesByID[files[index].id] else { continue }
            for (field, value) in update.values {
                files[index].apply(.set(value), to: field)
            }
            if let artwork = update.artwork {
                files[index].applyArtwork(.replace(artwork))
            }
        }

        guard !before.isEmpty, snapshots(for: targetIDs) != before else {
            statusMessage = "No missing metadata to apply"
            return
        }
        registerUndo(restoring: before, actionName: "Catalog Metadata")
        statusMessage = "Applied catalog metadata to \(before.count) file(s)"
    }

    @discardableResult
    func renameFiles(_ previews: [FileRenamePreview], actionName: String) async -> Bool {
        let operations = previews.map(\.operation).filter(\.isChange)
        guard !isSaving, !isRenaming else { return false }
        guard let issue = previews.compactMap(\.issue).first else {
            return await performRename(operations, actionName: actionName)
        }
        statusMessage = issue
        return false
    }

    @discardableResult
    func applyTextTransformation(_ plan: TextTransformationPlan) async -> Bool {
        guard !isSaving, !isRenaming else { return false }
        if let issue = plan.filenameChanges.compactMap(\.issue).first {
            statusMessage = issue
            return false
        }

        let operations = plan.filenameChanges.map(\.operation).filter(\.isChange)
        let destinations = Dictionary(uniqueKeysWithValues: operations.map { ($0.source, $0.destination) })
        undoManager?.beginUndoGrouping()
        defer {
            undoManager?.endUndoGrouping()
            undoManager?.setActionName("Transform Text")
        }

        if !operations.isEmpty,
           !(await performRename(operations, actionName: "Transform Filenames")) {
            return false
        }
        let translated = plan.metadataEdits.map { edit in
            PlannedMetadataEdit(
                fileURL: destinations[edit.fileURL] ?? edit.fileURL,
                values: edit.values
            )
        }
        applyMetadataPlan(translated, actionName: "Transform Metadata")
        statusMessage = "Applied text actions"
        return true
    }

    private func apply(
        _ edit: MetadataEdit,
        to field: MetadataField,
        fileIDs targetIDs: Set<AudioFile.ID>,
        actionName: String
    ) {
        let before = snapshots(for: targetIDs)
        for index in files.indices where targetIDs.contains(files[index].id) {
            files[index].apply(edit, to: field)
        }
        guard snapshots(for: targetIDs) != before else { return }
        registerUndo(restoring: before, actionName: actionName)
        statusMessage = "\(actionName) for \(targetIDs.count) file(s)"
    }

    private func applyArtwork(
        _ edit: ArtworkEdit,
        to targetIDs: Set<AudioFile.ID>,
        actionName: String
    ) {
        let before = snapshots(for: targetIDs)
        for index in files.indices where targetIDs.contains(files[index].id) {
            files[index].applyArtwork(edit)
        }
        guard snapshots(for: targetIDs) != before else { return }
        registerUndo(restoring: before, actionName: actionName)
        statusMessage = "\(actionName) for \(targetIDs.count) file(s)"
    }

    private func performRename(
        _ operations: [FileRenameOperation],
        actionName: String,
        registersUndo: Bool = true
    ) async -> Bool {
        guard !operations.isEmpty else {
            statusMessage = "No filenames need changing"
            return true
        }
        isRenaming = true
        statusMessage = "Renaming \(operations.count) file(s)…"
        do {
            try await renamer.rename(operations)
            let destinations = Dictionary(uniqueKeysWithValues: operations.map { ($0.source, $0.destination) })
            let selectedBefore = selection
            for index in files.indices {
                if let destination = destinations[files[index].id] {
                    files[index].move(to: destination)
                }
            }
            selection = Set(selectedBefore.map { destinations[$0] ?? $0 })
            if registersUndo { registerRenameUndo(operations, actionName: actionName) }
            isRenaming = false
            statusMessage = "Renamed \(operations.count) file(s)"
            return true
        } catch {
            isRenaming = false
            let source = operations.first?.source ?? URL(fileURLWithPath: "/")
            let reason = error.localizedDescription
            failures.append(ImportFailure(url: source, reason: "Rename — \(reason)"))
            statusMessage = reason
            return false
        }
    }

    private func registerRenameUndo(_ operations: [FileRenameOperation], actionName: String) {
        guard let undoManager else { return }
        let inverse = operations.map {
            FileRenameOperation(source: $0.destination, destination: $0.source)
        }
        undoManager.registerUndo(withTarget: self) { target in
            target.registerRenameUndo(inverse, actionName: actionName)
            Task { @MainActor in
                _ = await target.performRename(
                    inverse,
                    actionName: actionName,
                    registersUndo: false
                )
            }
        }
        undoManager.setActionName(actionName)
    }

    private func snapshots(for ids: Set<AudioFile.ID>) -> [AudioFile] {
        files.filter { ids.contains($0.id) }
    }

    private func registerUndo(restoring snapshots: [AudioFile], actionName: String) {
        guard !snapshots.isEmpty, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.restore(snapshots, actionName: actionName)
        }
        undoManager.setActionName(actionName)
    }

    private func restore(_ snapshots: [AudioFile], actionName: String) {
        let ids = Set(snapshots.map(\.id))
        let reciprocal = self.snapshots(for: ids)
        let replacements = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })
        for index in files.indices {
            if let replacement = replacements[files[index].id] {
                files[index] = replacement
            }
        }
        registerUndo(restoring: reciprocal, actionName: actionName)
        statusMessage = actionName
    }

    private func saveFiles(withIDs ids: Set<AudioFile.ID>) async {
        guard !isSaving, !isRenaming, !ids.isEmpty else { return }
        let jobs = files.filter { ids.contains($0.id) && $0.isDirty }
        guard !jobs.isEmpty else { return }
        guard requestFolderAccessIfNeeded(for: jobs.map(\.url)) else { return }

        undoManager?.removeAllActions()
        isSaving = true
        saveTotalCount = jobs.count
        savedCount = 0
        statusMessage = "Saving metadata… 0 / \(jobs.count)"
        let writer = self.writer

        await withTaskGroup(of: (URL, ErrorEnvelope?).self) { group in
            var iterator = jobs.makeIterator()

            func addNext() {
                guard let file = iterator.next() else { return }
                group.addTask {
                    do {
                        try await writer.write(metadata: file.metadata, changes: file.pendingChanges, to: file.url)
                        return (file.id, nil)
                    } catch {
                        return (file.id, ErrorEnvelope(error))
                    }
                }
            }

            for _ in 0..<min(4, jobs.count) { addNext() }
            while let (id, error) = await group.next() {
                savedCount += 1
                if let index = files.firstIndex(where: { $0.id == id }) {
                    if let error {
                        files[index].errorMessage = error.message
                        failures.append(ImportFailure(url: id, reason: "Save — \(error.message)"))
                    } else {
                        files[index].markSaved()
                    }
                }
                statusMessage = "Saving metadata… \(savedCount) / \(saveTotalCount)"
                addNext()
            }
        }

        isSaving = false
        let failed = jobs.count - jobs.filter { job in
            files.first(where: { $0.id == job.id })?.isDirty == false
        }.count
        statusMessage = failed == 0 ? "Saved \(jobs.count) file(s)" : "Saved with \(failed) failure(s)"
    }

    private func confirmDiscardIfNeeded(_ count: Int) -> Bool {
        guard count > 0, preferences.confirmDestructiveOperations else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard unsaved changes?"
        alert.informativeText = "\(count) file(s) have pending metadata changes. The audio files have not been modified."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Changes")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func finishCancelledImport(ifCurrent importID: UUID) {
        guard currentImportID == importID else { return }
        currentImportID = nil
        isImporting = false
        statusMessage = "Import cancelled"
    }

    private func retainSecurityScope(for urls: [URL]) {
        for url in urls {
            let standardized = url.standardizedFileURL
            guard !securityScopedRoots.contains(standardized) else { continue }
            if standardized.startAccessingSecurityScopedResource() {
                securityScopedRoots.insert(standardized)
            }
        }
    }

    private func restoreSavedFolderAccess() {
        retainSecurityScope(for: preferences.restoredFolderAccessURLs())
    }

    private func requestFolderAccessIfNeeded(for urls: [URL]) -> Bool {
        let parents = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        for parent in parents where !hasDirectoryScope(covering: parent) {
            let panel = NSOpenPanel()
            panel.title = "Allow TagMason to Save Safely"
            panel.message = "Choose “\(parent.lastPathComponent)” so TagMason can create and validate a temporary copy beside your media before replacing it. This permission is remembered."
            panel.prompt = "Allow Folder"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = false
            panel.directoryURL = parent

            guard panel.runModal() == .OK, let granted = panel.url else {
                statusMessage = "Save cancelled — folder access is required for preservation-safe writes"
                return false
            }
            let standardized = granted.standardizedFileURL
            guard Self.directory(standardized, contains: parent) else {
                statusMessage = "Choose \(parent.lastPathComponent) or one of its parent folders"
                return false
            }
            retainSecurityScope(for: [standardized])
            guard hasDirectoryScope(covering: parent) else {
                statusMessage = "macOS did not grant access to \(parent.lastPathComponent)"
                return false
            }
            do {
                try preferences.rememberFolderAccess(to: standardized)
            } catch {
                Self.logger.error("Could not persist folder permission: \(error.localizedDescription, privacy: .public)")
                // The current security scope is still valid for this session.
            }
        }
        return true
    }

    private func hasDirectoryScope(covering directory: URL) -> Bool {
        securityScopedRoots.contains { root in
            guard (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                return false
            }
            return Self.directory(root, contains: directory)
        }
    }

    private static func directory(_ root: URL, contains candidate: URL) -> Bool {
        let rootComponents = root.standardizedFileURL.pathComponents
        let candidateComponents = candidate.standardizedFileURL.pathComponents
        return candidateComponents.count >= rootComponents.count
            && Array(candidateComponents.prefix(rootComponents.count)) == rootComponents
    }

    private func releaseSecurityScopes() {
        for url in securityScopedRoots {
            url.stopAccessingSecurityScopedResource()
        }
        securityScopedRoots.removeAll()
        restoreSavedFolderAccess()
    }
}
