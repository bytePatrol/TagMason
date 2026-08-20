import AppKit
import SwiftUI
import TagMasonCore

struct LibraryView: View {
    @Environment(\.undoManager) private var undoManager
    @State private var viewModel: LibraryViewModel
    @State private var sortOrder = [KeyPathComparator(\AudioFile.filename)]
    @State private var showingFailures = false
    @State private var activePowerTool: PowerToolSheet?
    @State private var searchText = ""
    @State private var searchPresented = false
    @State private var smartFilter = LibrarySmartFilter.all
    @State private var playback = AudioPlaybackController()
    @State private var actionGroupStore = ActionGroupStore()

    let preferences: AppPreferences

    init(preferences: AppPreferences = AppPreferences()) {
        self.preferences = preferences
        _viewModel = State(initialValue: LibraryViewModel(preferences: preferences))
    }

    private var displayedFiles: [AudioFile] {
        let analysis = LibraryAnalyzer.analyze(viewModel.files)
        return viewModel.files
            .filter { smartFilter.matches($0, analysis: analysis) && LibrarySearch.matches($0, query: searchText) }
            .sorted(using: sortOrder)
    }

    private var selectedFilesInDisplayOrder: [AudioFile] {
        displayedFiles.filter { viewModel.selection.contains($0.id) }
    }

    private var libraryAnalysis: LibraryAnalysis {
        LibraryAnalyzer.analyze(viewModel.files)
    }

    var body: some View {
        VStack(spacing: 0) {
            workspaceHeader
            toolStrip
            HStack(spacing: 0) {
                filterSidebar
                Group {
                    if viewModel.files.isEmpty && !viewModel.isImporting {
                        emptyLibrary
                    } else {
                        fileTable
                    }
                }
                .frame(minWidth: 650)
                if preferences.inspectorVisible {
                    SelectionInspector(viewModel: viewModel)
                        .frame(width: 320)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PlaybackBar(file: viewModel.singleSelectedFile, playback: playback)
            statusBar
        }
        .background(TagMasonDesign.window)
        .overlay { WindowChromeConfigurator().allowsHitTesting(false) }
        .background(WindowFrameAutosaver(name: "TagMason.MainWindow"))
        .sheet(item: $activePowerTool) { tool in powerToolSheet(tool) }
        .sheet(isPresented: $showingFailures) { ErrorSummaryView(viewModel: viewModel) }
        .modifier(LibraryFocusedCommands(
            viewModel: viewModel
        ))
        .modifier(LibraryFocusedSelection(
            viewModel: viewModel,
            preferences: preferences,
            searchPresented: $searchPresented
        ))
        .modifier(LibraryFocusedPowerTools(
            activePowerTool: $activePowerTool,
            disabled: powerToolsDisabled
        ))
        .modifier(LibraryPlaybackIntegration(
            playback: playback,
            selectedFile: viewModel.singleSelectedFile
        ))
        .modifier(LibraryFileIntegration(viewModel: viewModel, undoManager: undoManager))
    }

    private var emptyLibrary: some View {
        ZStack {
            TagMasonDesign.canvas
            VStack(spacing: 16) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(TagMasonDesign.accent)
                VStack(spacing: 5) {
                    Text("No Media Files")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(TagMasonDesign.primaryText)
                    Text("Add files or a folder, or drag MP3 and MP4 files here.")
                        .font(TagMasonDesign.tableText)
                        .foregroundStyle(TagMasonDesign.secondaryText)
                }
                HStack(spacing: 10) {
                    Button("Add Files") { viewModel.showFilesPanel() }
                    Button("Add Folder") { viewModel.showFolderPanel() }
                        .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
            }
            .padding(34)
            .background(TagMasonDesign.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(TagMasonDesign.border, lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var workspaceHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Spacer().frame(width: 54)
                Text("TagMason — Music Library")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TagMasonDesign.primaryText)
                    .lineLimit(1)
            }
            .frame(width: 220, alignment: .leading)

            Spacer()

            HStack(spacing: 12) {
                CompactToolbarButton(title: "Add Files", systemImage: "plus") { viewModel.showFilesPanel() }
                CompactToolbarButton(title: "Add Folder", systemImage: "folder.badge.plus") { viewModel.showFolderPanel() }
                headerDivider
                CompactToolbarButton(
                    title: "Save",
                    systemImage: "square.and.arrow.down",
                    isPrimary: viewModel.dirtyCount > 0,
                    isDisabled: viewModel.dirtyCount == 0 || viewModel.isSaving || viewModel.isRenaming
                ) { Task { await viewModel.save() } }
                CompactToolbarButton(
                    title: "Revert",
                    systemImage: "arrow.uturn.backward",
                    isDisabled: viewModel.dirtyCount == 0 || viewModel.isSaving || viewModel.isRenaming
                ) { viewModel.revertSelection() }
                CompactToolbarButton(
                    title: "Remove",
                    systemImage: "trash",
                    isDisabled: viewModel.selection.isEmpty || viewModel.isRenaming
                ) { viewModel.removeSelected() }
                headerDivider
                CompactToolbarButton(
                    title: playback.isPlaying ? "Pause" : "Play",
                    systemImage: playback.isPlaying ? "pause.circle" : "play.circle",
                    isDisabled: viewModel.singleSelectedFile == nil
                ) { playback.toggle() }
                CompactToolbarButton(
                    title: "Inspector",
                    systemImage: "sidebar.right",
                    isActive: preferences.inspectorVisible
                ) { preferences.inspectorVisible.toggle() }
                Button {
                    activePowerTool = .metadataLookup
                } label: {
                    Text("Enrich Metadata")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(TagMasonDesign.accent, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(powerToolsDisabled)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(TagMasonDesign.toolbar)
        .overlay(alignment: .bottom) { Divider().background(TagMasonDesign.border) }
    }

    private var headerDivider: some View {
        Rectangle()
            .fill(TagMasonDesign.border)
            .frame(width: 1, height: 28)
    }

    private var toolStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 3) {
                toolStripButton("Filename → Tag", .filenameToTag, active: true)
                toolStripButton("Tag → Filename", .tagToFilename)
                toolStripButton("Auto Number", .autoNumber)
                toolStripButton("Text Actions", .textActions)
                toolStripButton("Action Groups", .actionGroups)
            }
            .padding(3)
            .background(TagMasonDesign.field, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(TagMasonDesign.border, lineWidth: 1)
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(TagMasonDesign.tertiaryText)
                TextField("artist:, year<, modified:true", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(TagMasonDesign.tableText)
                    .foregroundStyle(TagMasonDesign.primaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(width: 280)
            .background(TagMasonDesign.field, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(TagMasonDesign.border, lineWidth: 1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(TagMasonDesign.toolbar)
        .overlay(alignment: .bottom) { Divider().background(TagMasonDesign.border) }
    }

    private func toolStripButton(_ title: String, _ tool: PowerToolSheet, active: Bool = false) -> some View {
        Button {
            activePowerTool = tool
        } label: {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? TagMasonDesign.primaryText : TagMasonDesign.secondaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? TagMasonDesign.toolbar : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(powerToolsDisabled)
    }

    private var filterSidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("LIBRARY")
                .font(TagMasonDesign.sectionHeader)
                .foregroundStyle(TagMasonDesign.tertiaryText)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 4)

            sidebarFilter(.all)
            sidebarFilter(.missingMetadata)
            sidebarFilter(.modified)
            sidebarFilter(.errors)
            sidebarFilter(.potentialDuplicates, title: "Duplicates")

            Spacer()
        }
        .frame(width: 220)
        .background(TagMasonDesign.toolbar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(TagMasonDesign.border).frame(width: 1)
        }
    }

    private func sidebarFilter(_ filter: LibrarySmartFilter, title: String? = nil, systemImage: String? = nil) -> some View {
        let selected = smartFilter == filter
        return Button {
            smartFilter = filter
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage ?? filter.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 16)
                Text(title ?? filter.label)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                Spacer()
                Text("\(count(for: filter))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? TagMasonDesign.primaryText : TagMasonDesign.tertiaryText)
            }
            .foregroundStyle(selected ? TagMasonDesign.primaryText : TagMasonDesign.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? TagMasonDesign.accent : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
    }

    private func count(for filter: LibrarySmartFilter) -> Int {
        viewModel.files.count { filter.matches($0, analysis: libraryAnalysis) }
    }

    private var fileTable: some View {
        LibraryFileTable(
            files: displayedFiles,
            viewModel: viewModel,
            selection: $viewModel.selection,
            sortOrder: $sortOrder,
            activePowerTool: $activePowerTool,
            playback: playback,
            isImporting: viewModel.isImporting
        ) {
            searchText = ""
            smartFilter = .all
        }
    }

    private func statusIndicators(for file: AudioFile) -> some View {
        HStack(spacing: 4) {
            if file.isDirty {
                Image(systemName: "pencil.line")
                    .foregroundStyle(TagMasonDesign.accent)
                    .help("Modified")
            }
            if hasMissingDisplayMetadata(file) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(TagMasonDesign.orange)
                    .help("Missing metadata")
            }
            if file.errorMessage != nil {
                Image(systemName: "exclamationmark.octagon")
                    .foregroundStyle(TagMasonDesign.red)
                    .help(file.errorMessage ?? "Save error")
            }
            if !file.metadata.artworks.isEmpty {
                Image(systemName: "photo")
                    .foregroundStyle(TagMasonDesign.green)
                    .help("Artwork present")
            }
            if !file.metadata.codec.isEmpty {
                Image(systemName: file.url.pathExtension.localizedCaseInsensitiveCompare("mp4") == .orderedSame ? "film" : "music.note")
                    .foregroundStyle(TagMasonDesign.tertiaryText)
                    .help(file.metadata.codec)
            }
        }
        .font(.system(size: 11, weight: .medium))
    }

    private func filenameCell(for file: AudioFile) -> some View {
        HStack(spacing: 6) {
            if file.isDirty {
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(TagMasonDesign.accent)
                    .accessibilityLabel("Modified")
            }
            Text(file.filename)
            if file.errorMessage != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(TagMasonDesign.orange)
                    .accessibilityLabel("Save error")
            }
        }
        .font(TagMasonDesign.tableText)
    }

    private func hasMissingDisplayMetadata(_ file: AudioFile) -> Bool {
        file.metadata.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || file.metadata.year == nil
            || file.metadata.genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func selectionContextMenu(_ selection: Set<AudioFile.ID>) -> some View {
        Button("Save Selected") {
            viewModel.selection = selection
            Task { await viewModel.save() }
        }
        Button("Revert Pending Changes") {
            viewModel.selection = selection
            viewModel.revertSelection()
        }
        Divider()
        Button("Auto Number…") { activate(.autoNumber, selection: selection) }
        Button("Look Up Missing Metadata…") { activate(.metadataLookup, selection: selection) }
        Button("Tag → Filename…") { activate(.tagToFilename, selection: selection) }
        Button("Artist – Title from Filename…") { activate(.filenameToTag, selection: selection) }
        Button("Text Actions…") { activate(.textActions, selection: selection) }
        Button("Action Groups…") { activate(.actionGroups, selection: selection) }
        Divider()
        Button(playback.loadedURL == viewModel.files.first(where: { selection.contains($0.id) })?.url && playback.isPlaying
               ? "Pause Preview" : "Play Preview") {
            viewModel.selection = selection
            playback.load(viewModel.singleSelectedFile)
            playback.toggle()
        }
        .disabled(selection.count != 1)
        Button("Reveal in Finder") { viewModel.revealInFinder(selection) }
        Button("Copy File Path") { viewModel.copyPaths(selection) }
        Divider()
        Button("Remove from List") {
            viewModel.selection = selection
            viewModel.removeSelected()
        }
        .disabled(selection.isEmpty)
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            if viewModel.isImporting {
                if viewModel.discoveredCount == 0 {
                    ProgressView().controlSize(.small).accessibilityLabel("Discovering files")
                } else {
                    ProgressView(value: Double(viewModel.processedCount), total: Double(viewModel.discoveredCount))
                        .controlSize(.small)
                        .frame(width: 110)
                        .accessibilityLabel("Import progress")
                        .accessibilityValue("\(viewModel.processedCount) of \(viewModel.discoveredCount)")
                }
            }
            if viewModel.isSaving {
                ProgressView(value: Double(viewModel.savedCount), total: Double(max(1, viewModel.saveTotalCount)))
                    .controlSize(.small)
                    .frame(width: 110)
                    .accessibilityLabel("Save progress")
                    .accessibilityValue("\(viewModel.savedCount) of \(viewModel.saveTotalCount)")
            }
            if viewModel.isRenaming {
                ProgressView().controlSize(.small).accessibilityLabel("Rename in progress")
            }
            Text(viewModel.statusMessage)
                .foregroundStyle(TagMasonDesign.secondaryText)
                .lineLimit(1)
                .accessibilityLabel("Status: \(viewModel.statusMessage)")
            Spacer()
            if !viewModel.failures.isEmpty {
                Button { showingFailures = true } label: {
                    Label("\(viewModel.failures.count) Errors", systemImage: "exclamationmark.triangle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .help("Show error summary")
            }
            if displayedFiles.count != viewModel.files.count {
                statusCount("Visible", "\(displayedFiles.count) of \(viewModel.files.count)")
            } else {
                statusCount("Total", "\(viewModel.files.count) files")
            }
            statusCount("Selected", "\(viewModel.selectedCount)")
            statusCount("Modified", "\(viewModel.dirtyCount)", color: viewModel.dirtyCount > 0 ? TagMasonDesign.accent : TagMasonDesign.primaryText)
            statusCount("Errors", "\(viewModel.failures.count)", color: viewModel.failures.isEmpty ? TagMasonDesign.primaryText : TagMasonDesign.red)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 16)
        .frame(height: 28)
        .background(TagMasonDesign.window)
        .overlay(alignment: .top) { Rectangle().fill(TagMasonDesign.border).frame(height: 1) }
    }

    private func statusCount(_ label: String, _ value: String, color: Color = TagMasonDesign.primaryText) -> some View {
        Text("\(label): ")
            .foregroundStyle(TagMasonDesign.secondaryText)
        + Text(value)
            .foregroundStyle(color)
            .fontWeight(.semibold)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem {
            Menu {
                Picker("Smart Filter", selection: $smartFilter) {
                    ForEach(LibrarySmartFilter.allCases) { filter in
                        Label(filter.label, systemImage: filter.systemImage).tag(filter)
                    }
                }
            } label: {
                Label(smartFilter == .all ? "Filter" : smartFilter.label, systemImage: "line.3.horizontal.decrease.circle")
            }
            .help("Filter the library by missing metadata, modifications, or errors")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { viewModel.showFilesPanel() } label: { Label("Add Files", systemImage: "doc.badge.plus") }
                .help("Add MP3 or MP4 files (⌘O)")
            Button { viewModel.showFolderPanel() } label: { Label("Add Folder", systemImage: "folder.badge.plus") }
                .help("Add a folder (⇧⌘O)")
            if viewModel.isImporting {
                Button(role: .cancel) { viewModel.cancelImport() } label: { Label("Cancel Import", systemImage: "xmark.circle") }
            }
            Button { Task { await viewModel.save() } } label: { Label("Save", systemImage: "square.and.arrow.down") }
                .disabled(viewModel.dirtyCount == 0 || viewModel.isSaving || viewModel.isRenaming)
                .help("Save pending changes (⌘S)")
            Button { viewModel.revertSelection() } label: { Label("Revert", systemImage: "arrow.uturn.backward") }
                .disabled(viewModel.dirtyCount == 0 || viewModel.isSaving || viewModel.isRenaming)
            Button { activePowerTool = .autoNumber } label: { Label("Auto Number", systemImage: "number") }
                .disabled(powerToolsDisabled)
            Menu {
                Button("Tag → Filename…") { activePowerTool = .tagToFilename }
                Button("Artist – Title from Filename…") { activePowerTool = .filenameToTag }
            } label: { Label("Convert", systemImage: "arrow.left.arrow.right") }
                .disabled(powerToolsDisabled)
            Menu {
                Button("Look Up Missing Metadata…") { activePowerTool = .metadataLookup }
                Divider()
                Button("Text Actions…") { activePowerTool = .textActions }
                Button("Action Groups…") { activePowerTool = .actionGroups }
            } label: { Label("Actions", systemImage: "wand.and.stars") }
            .disabled(powerToolsDisabled)
            Button { playback.toggle() } label: {
                Label(playback.isPlaying ? "Pause" : "Play", systemImage: playback.isPlaying ? "pause.fill" : "play.fill")
            }
            .disabled(viewModel.singleSelectedFile == nil)
            .help("Play or pause the selected track (⌥Space)")
            Button { viewModel.removeSelected() } label: { Label("Remove", systemImage: "minus") }
                .disabled(viewModel.selection.isEmpty || viewModel.isRenaming)
            Button { preferences.inspectorVisible.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                .help(preferences.inspectorVisible ? "Hide inspector (⌥⌘I)" : "Show inspector (⌥⌘I)")
        }
    }

    private var powerToolsDisabled: Bool {
        selectedFilesInDisplayOrder.isEmpty || viewModel.isSaving || viewModel.isRenaming
    }

    private func activate(_ tool: PowerToolSheet, selection: Set<AudioFile.ID>) {
        viewModel.selection = selection
        activePowerTool = tool
    }

    @ViewBuilder
    private func powerToolSheet(_ tool: PowerToolSheet) -> some View {
        switch tool {
        case .metadataLookup:
            MetadataLookupSheet(files: selectedFilesInDisplayOrder, viewModel: viewModel)
        case .autoNumber:
            AutoNumberingSheet(files: selectedFilesInDisplayOrder, viewModel: viewModel, initialPadding: preferences.trackPadding)
        case .tagToFilename:
            TagToFilenameSheet(
                files: selectedFilesInDisplayOrder,
                viewModel: viewModel,
                replacementCharacter: preferences.replacementCharacter
            )
        case .filenameToTag:
            FilenameToTagSheet(files: selectedFilesInDisplayOrder, viewModel: viewModel)
        case .textActions:
            TextActionsSheet(files: selectedFilesInDisplayOrder, viewModel: viewModel)
        case .actionGroups:
            ActionGroupsSheet(
                files: selectedFilesInDisplayOrder,
                viewModel: viewModel,
                store: actionGroupStore
            )
        }
    }
}

private enum PowerToolSheet: String, Identifiable {
    case metadataLookup, autoNumber, tagToFilename, filenameToTag, textActions, actionGroups
    var id: Self { self }
}

private struct LibraryFileTable: View {
    let files: [AudioFile]
    let viewModel: LibraryViewModel
    @Binding var selection: Set<AudioFile.ID>
    @Binding var sortOrder: [KeyPathComparator<AudioFile>]
    @Binding var activePowerTool: PowerToolSheet?
    let playback: AudioPlaybackController
    let isImporting: Bool
    let clearFilters: () -> Void

    var body: some View {
        Table(files, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Status") { file in
                statusIndicators(for: file)
            }
            .width(min: 62, ideal: 90, max: 100)

            TableColumn("Filename", value: \.filename) { file in
                filenameCell(for: file)
            }
            .width(min: 160, ideal: 240)

            TableColumn("Title", value: \.title) { file in
                EditableMetadataCell(file: file, field: .title, viewModel: viewModel)
            }
            .width(min: 130, ideal: 200)

            TableColumn("Artist", value: \.artist) { file in
                EditableMetadataCell(file: file, field: .artist, viewModel: viewModel)
            }
            .width(min: 120, ideal: 170)

            TableColumn("Album", value: \.album) { file in
                EditableMetadataCell(file: file, field: .album, viewModel: viewModel)
            }
            .width(min: 120, ideal: 180)

            TableColumn("Track", value: \.trackSortValue) { file in
                Text(file.trackDisplay).monospacedDigit()
            }
            .width(min: 60, ideal: 75, max: 95)

            TableColumn("Year", value: \.yearSortValue) { file in
                Text(file.yearDisplay).monospacedDigit()
            }
            .width(min: 55, ideal: 65, max: 80)

            TableColumn("Genre", value: \.genre) { file in
                EditableMetadataCell(file: file, field: .genre, viewModel: viewModel)
            }
            .width(min: 95, ideal: 130)

            TableColumn("Duration", value: \.durationSortValue) { file in
                Text(file.durationDisplay).monospacedDigit()
            }
            .width(min: 70, ideal: 80, max: 95)

            TableColumn("Format") { file in
                Text(file.metadata.codec)
                    .lineLimit(1)
            }
            .width(min: 90, ideal: 120)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .font(TagMasonDesign.tableText)
        .scrollContentBackground(.hidden)
        .background(TagMasonDesign.canvas)
        .overlay {
            if files.isEmpty, !isImporting {
                ContentUnavailableView {
                    Label("No Matches", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Try a different search or smart filter.")
                } actions: {
                    Button("Clear Filters", action: clearFilters)
                }
            }
        }
        .contextMenu(forSelectionType: AudioFile.ID.self) { selected in
            contextMenu(selected)
        } primaryAction: { _ in }
    }

    @ViewBuilder
    private func contextMenu(_ selected: Set<AudioFile.ID>) -> some View {
        Button("Save Selected") {
            selection = selected
            Task { await viewModel.save() }
        }
        Button("Revert Pending Changes") {
            selection = selected
            viewModel.revertSelection()
        }
        Divider()
        Button("Auto Number…") { activate(.autoNumber, selected) }
        Button("Look Up Missing Metadata…") { activate(.metadataLookup, selected) }
        Button("Tag → Filename…") { activate(.tagToFilename, selected) }
        Button("Artist – Title from Filename…") { activate(.filenameToTag, selected) }
        Button("Text Actions…") { activate(.textActions, selected) }
        Button("Action Groups…") { activate(.actionGroups, selected) }
        Divider()
        Button("Play Preview") {
            selection = selected
            playback.load(viewModel.singleSelectedFile)
            playback.toggle()
        }
        .disabled(selected.count != 1)
        Button("Reveal in Finder") { viewModel.revealInFinder(selected) }
        Button("Copy File Path") { viewModel.copyPaths(selected) }
        Divider()
        Button("Remove from List") {
            selection = selected
            viewModel.removeSelected()
        }
        .disabled(selected.isEmpty)
    }

    private func activate(_ tool: PowerToolSheet, _ selected: Set<AudioFile.ID>) {
        selection = selected
        activePowerTool = tool
    }

    private func statusIndicators(for file: AudioFile) -> some View {
        HStack(spacing: 4) {
            if file.isDirty {
                Image(systemName: "pencil.line").foregroundStyle(TagMasonDesign.accent).help("Modified")
            }
            if hasMissingDisplayMetadata(file) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(TagMasonDesign.orange).help("Missing metadata")
            }
            if file.errorMessage != nil {
                Image(systemName: "exclamationmark.octagon").foregroundStyle(TagMasonDesign.red).help(file.errorMessage ?? "Save error")
            }
            if !file.metadata.artworks.isEmpty {
                Image(systemName: "photo").foregroundStyle(TagMasonDesign.green).help("Artwork present")
            }
            if !file.metadata.codec.isEmpty {
                Image(systemName: file.url.pathExtension.localizedCaseInsensitiveCompare("mp4") == .orderedSame ? "film" : "music.note")
                    .foregroundStyle(TagMasonDesign.tertiaryText)
                    .help(file.metadata.codec)
            }
        }
        .font(.system(size: 11, weight: .medium))
    }

    private func filenameCell(for file: AudioFile) -> some View {
        HStack(spacing: 6) {
            if file.isDirty {
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(TagMasonDesign.accent)
                    .accessibilityLabel("Modified")
            }
            Text(file.filename)
            if file.errorMessage != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(TagMasonDesign.orange)
                    .accessibilityLabel("Save error")
            }
        }
    }

    private func hasMissingDisplayMetadata(_ file: AudioFile) -> Bool {
        file.metadata.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || file.metadata.year == nil
            || file.metadata.genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private struct ErrorSummaryView: View {
    let viewModel: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var failures: [ImportFailure] {
        guard !searchText.isEmpty else { return viewModel.failures }
        return viewModel.failures.filter {
            $0.url.lastPathComponent.localizedCaseInsensitiveContains(searchText)
                || $0.reason.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("File Operation Errors")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(TagMasonDesign.primaryText)
                    Text("\(viewModel.failures.count) operation(s) need attention")
                        .font(TagMasonDesign.tableText)
                        .foregroundStyle(TagMasonDesign.secondaryText)
                }
                Spacer()
            }
            .padding(20)
            Rectangle().fill(TagMasonDesign.border).frame(height: 1)
            List(failures) { failure in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.octagon")
                        .foregroundStyle(TagMasonDesign.red)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(failure.url.lastPathComponent)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TagMasonDesign.primaryText)
                        Text(failure.reason)
                            .font(TagMasonDesign.tableText)
                            .foregroundStyle(TagMasonDesign.secondaryText)
                        Text(failure.url.path)
                            .font(.system(size: 10).monospaced())
                            .foregroundStyle(TagMasonDesign.tertiaryText)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([failure.url]) }
                        .controlSize(.small)
                }
                .padding(.vertical, 4)
                .contextMenu {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([failure.url]) }
                    Button("Copy Details") { copy([failure]) }
                }
            }
            .searchable(text: $searchText, prompt: "Search errors")
            .scrollContentBackground(.hidden)
            .background(TagMasonDesign.canvas)
            Rectangle().fill(TagMasonDesign.border).frame(height: 1)
            HStack {
                Button("Copy Summary") { copy(viewModel.failures) }.disabled(viewModel.failures.isEmpty)
                Button("Clear") {
                    viewModel.clearFailures()
                    dismiss()
                }
                .disabled(viewModel.failures.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .background(TagMasonDesign.toolbar)
            .padding(16)
        }
        .background(TagMasonDesign.window)
        .foregroundStyle(TagMasonDesign.primaryText)
        .frame(minWidth: 680, minHeight: 440)
    }

    private func copy(_ failures: [ImportFailure]) {
        let summary = failures.map { "\($0.url.path)\n  \($0.reason)" }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary, forType: .string)
    }
}

private struct PlaybackBar: View {
    let file: AudioFile?
    let playback: AudioPlaybackController

    var body: some View {
        HStack(spacing: 14) {
            Button { playback.toggle() } label: {
                Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(file == nil ? TagMasonDesign.tertiaryText : TagMasonDesign.accent)
            }
            .buttonStyle(.borderless)
            .disabled(file == nil)
            .accessibilityLabel(playback.isPlaying ? "Pause preview" : "Play preview")

            VStack(alignment: .leading, spacing: 2) {
                Text(file?.filename ?? "No media selected")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TagMasonDesign.primaryText)
                    .lineLimit(1)
                Text(nowPlayingSubtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(TagMasonDesign.secondaryText)
                    .lineLimit(1)
            }
            .frame(width: 260, alignment: .leading)

            Text(time(playback.elapsed))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(TagMasonDesign.secondaryText)

            Slider(
                value: Binding(
                    get: { min(playback.elapsed, max(playback.duration, 1)) },
                    set: { playback.seek(to: $0) }
                ),
                in: 0...max(playback.duration, 1)
            )
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(time(playback.elapsed)) of \(time(playback.duration))")
            .disabled(file == nil)

            Text(time(playback.duration))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(TagMasonDesign.secondaryText)

            if let error = playback.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(error)
                    .accessibilityLabel("Playback error: \(error)")
            }

            Image(systemName: "waveform")
                .font(.system(size: 15))
                .foregroundStyle(TagMasonDesign.secondaryText)
            Slider(value: .constant(0.7))
                .frame(width: 90)
        }
        .padding(.horizontal, 16)
        .frame(height: 60)
        .background(TagMasonDesign.toolbar)
        .overlay(alignment: .top) { Rectangle().fill(TagMasonDesign.border).frame(height: 1) }
    }

    private var nowPlayingSubtitle: String {
        guard let file else { return "Select one file to preview audio or video." }
        let artist = file.metadata.artist.isEmpty ? "Unknown Artist" : file.metadata.artist
        let album = file.metadata.album.isEmpty ? "Unknown Album" : file.metadata.album
        let year = file.metadata.year.map(String.init) ?? "No year"
        return "\(artist) — \(album) (\(year))"
    }

    private func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let value = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

private struct WindowFrameAutosaver: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { view.window?.setFrameAutosaveName(name) }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.setFrameAutosaveName(name) }
    }
}

private struct EditableMetadataCell: View {
    let file: AudioFile
    let field: MetadataField
    let viewModel: LibraryViewModel
    @State private var draft = ""
    @State private var isEditing = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if isEditing {
                TextField(field.label, text: $draft)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { commit() }
                    .onExitCommand { cancel() }
            } else {
                Text(displayValue)
                    .foregroundStyle(displayValue == "—" ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginEditing() }
            }
        }
        .onAppear { draft = file.metadata.value(for: field) }
        .onChange(of: file.metadata.value(for: field)) { _, value in
            if !isEditing { draft = value }
        }
        .accessibilityLabel("\(field.label): \(displayValue)")
        .accessibilityHint("Double-click to edit")
    }

    private var displayValue: String {
        let value = file.metadata.value(for: field)
        return value.isEmpty ? "—" : value
    }

    private func beginEditing() {
        guard !viewModel.isSaving, !viewModel.isRenaming else { return }
        draft = file.metadata.value(for: field)
        viewModel.selection = [file.id]
        isEditing = true
        isFocused = true
    }

    private func commit() {
        if !draft.isEmpty, draft != file.metadata.value(for: field) {
            _ = viewModel.apply(value: draft, to: field, fileIDs: [file.id])
        }
        isEditing = false
        isFocused = false
    }

    private func cancel() {
        draft = file.metadata.value(for: field)
        isEditing = false
        isFocused = false
    }
}

private struct LibraryFocusedCommands: ViewModifier {
    let viewModel: LibraryViewModel

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.addFilesAction, viewModel.showFilesPanel)
            .focusedSceneValue(\.addFolderAction, viewModel.showFolderPanel)
            .focusedSceneValue(\.clearLibraryAction, viewModel.clearLibrary)
            .focusedSceneValue(\.saveAction, { Task { await viewModel.save() } })
            .focusedSceneValue(\.saveAllAction, { Task { await viewModel.saveAll() } })
            .focusedSceneValue(\.revertAction, viewModel.revertSelection)
    }
}

private struct LibraryFocusedSelection: ViewModifier {
    let viewModel: LibraryViewModel
    let preferences: AppPreferences
    @Binding var searchPresented: Bool

    private var removeAction: (() -> Void)? {
        viewModel.selection.isEmpty ? nil : { viewModel.removeSelected() }
    }

    private var revealAction: (() -> Void)? {
        viewModel.selection.isEmpty ? nil : { viewModel.revealInFinder() }
    }

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.focusSearchAction, { searchPresented = true })
            .focusedSceneValue(\.toggleInspectorAction, { preferences.inspectorVisible.toggle() })
            .focusedSceneValue(\.removeSelectionAction, removeAction)
            .focusedSceneValue(\.revealSelectionAction, revealAction)
    }
}

private struct LibraryFocusedPowerTools: ViewModifier {
    @Binding var activePowerTool: PowerToolSheet?
    let disabled: Bool

    private func action(_ tool: PowerToolSheet) -> (() -> Void)? {
        disabled ? nil : { activePowerTool = tool }
    }

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.autoNumberAction, action(.autoNumber))
            .focusedSceneValue(\.tagToFilenameAction, action(.tagToFilename))
            .focusedSceneValue(\.filenameToTagAction, action(.filenameToTag))
            .focusedSceneValue(\.textActionsAction, action(.textActions))
            .focusedSceneValue(\.actionGroupsAction, action(.actionGroups))
            .focusedSceneValue(\.metadataLookupAction, action(.metadataLookup))
    }
}

private struct LibraryFileIntegration: ViewModifier {
    let viewModel: LibraryViewModel
    let undoManager: UndoManager?

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                viewModel.importURLs(urls)
                return !urls.isEmpty
            } isTargeted: { viewModel.isDropTargeted = $0 }
            .overlay {
                if viewModel.isDropTargeted {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.tint, style: StrokeStyle(lineWidth: 3, dash: [8]))
                        .background(.tint.opacity(0.08))
                        .padding(10)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear {
                viewModel.connectUndoManager(undoManager)
                AppTerminationGuard.shared.viewModel = viewModel
                viewModel.importCommandLineFiles()
                let pendingURLs = ApplicationDelegate.consumePendingOpenURLs()
                if !pendingURLs.isEmpty { viewModel.importURLs(pendingURLs) }
            }
            .onChange(of: undoManager) { _, manager in viewModel.connectUndoManager(manager) }
    }
}

private struct LibraryPlaybackIntegration: ViewModifier {
    let playback: AudioPlaybackController
    let selectedFile: AudioFile?

    private var playbackAction: (() -> Void)? {
        selectedFile == nil ? nil : { playback.toggle() }
    }

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.playbackAction, playbackAction)
            .onChange(of: selectedFile?.id, initial: true) { _, _ in
                playback.load(selectedFile)
            }
    }
}

#Preview { LibraryView() }
