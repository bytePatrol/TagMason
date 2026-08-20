import SwiftUI
import TagMasonCore

struct SelectionInspector: View {
    let viewModel: LibraryViewModel
    @State private var drafts: [MetadataField: String] = [:]
    @State private var editingSelection = Set<AudioFile.ID>()
    @FocusState private var focusedField: MetadataField?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("METADATA INSPECTOR")
                    .font(TagMasonDesign.sectionHeader)
                    .foregroundStyle(TagMasonDesign.primaryText)
                Spacer()
                Text(selectionLabel)
                    .font(TagMasonDesign.smallCaption)
                    .foregroundStyle(TagMasonDesign.tertiaryText)
            }
            .padding(12)

            Rectangle().fill(TagMasonDesign.border).frame(height: 1)

            if viewModel.selection.isEmpty {
                ContentUnavailableView(
                    "No Selection",
                    systemImage: "cursorarrow.click",
                    description: Text("Select one or more files to edit their tags.")
                )
                .foregroundStyle(TagMasonDesign.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ArtworkEditor(viewModel: viewModel)
                            .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 10) {
                            fieldRow(.title)
                            fieldRow(.artist)
                            fieldRow(.album)
                            fieldRow(.albumArtist)
                            HStack(spacing: 8) {
                                fieldRow(.genre)
                                fieldRow(.year)
                            }
                            HStack(spacing: 8) {
                                fieldRow(.trackNumber)
                                fieldRow(.totalTracks)
                            }
                            fieldRow(.comment)
                        }

                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 10) {
                                fieldRow(.composer)
                                fieldRow(.discNumber)
                                fieldRow(.totalDiscs)
                                fieldRow(.grouping)
                                fieldRow(.bpm)
                                fieldRow(.copyright)
                                fieldRow(.publisher)
                                fieldRow(.encoder)
                                fieldRow(.isrc)
                                fieldRow(.sortTitle)
                                fieldRow(.sortArtist)
                                fieldRow(.sortAlbum)
                                fieldRow(.sortAlbumArtist)
                            }
                            .padding(.top, 8)
                        } label: {
                            Text("MORE TAGS")
                                .font(TagMasonDesign.sectionHeader)
                                .foregroundStyle(TagMasonDesign.secondaryText)
                        }

                        if let file = viewModel.singleSelectedFile {
                            libraryAnalysis(file)
                            mediaProperties(file)
                        }
                    }
                    .padding(12)
                }
                .disabled(viewModel.isSaving || viewModel.isRenaming)
            }

            Rectangle().fill(TagMasonDesign.border).frame(height: 1)

            HStack {
                Button("Revert") { viewModel.revertSelection() }
                    .disabled(viewModel.selectedDirtyCount == 0 || viewModel.isSaving || viewModel.isRenaming)
                Spacer()
                Button("Save") { Task { await viewModel.save() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.selectedDirtyCount == 0 || viewModel.isSaving || viewModel.isRenaming)
            }
            .padding(12)
        }
        .background(TagMasonDesign.panel)
        .foregroundStyle(TagMasonDesign.primaryText)
        .onAppear { refreshDrafts() }
        .onChange(of: viewModel.selection) { _, _ in
            if let focusedField { commit(focusedField, fileIDs: editingSelection) }
            editingSelection = viewModel.selection
            refreshDrafts()
        }
        .onChange(of: focusedField) { oldField, newField in
            if let oldField { commit(oldField, fileIDs: editingSelection) }
            if newField != nil { editingSelection = viewModel.selection }
        }
    }

    private var selectionLabel: String {
        viewModel.selectedCount == 1 ? "1 file" : "\(viewModel.selectedCount) files"
    }

    private func fieldRow(_ field: MetadataField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(field.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TagMasonDesign.secondaryText)
                if viewModel.selectionHasPendingChange(for: field) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(TagMasonDesign.accent)
                        .accessibilityLabel("Modified")
                }
            }

            HStack(spacing: 5) {
                TextField("", text: binding(for: field), prompt: Text(prompt(for: field)))
                    .textFieldStyle(.plain)
                    .font(TagMasonDesign.tableText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(TagMasonDesign.field, in: RoundedRectangle(cornerRadius: 4))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(TagMasonDesign.border, lineWidth: 1)
                    }
                    .focused($focusedField, equals: field)
                    .onSubmit { commit(field, fileIDs: editingSelection) }
                    .accessibilityLabel(field.label)

                Button {
                    viewModel.removeValue(for: field)
                    refreshDraft(field)
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(TagMasonDesign.tertiaryText)
                .help("Explicitly remove \(field.label) from the selection")
                .accessibilityLabel("Remove \(field.label)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func propertyRow(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .foregroundStyle(TagMasonDesign.primaryText)
                .multilineTextAlignment(.trailing)
        }
        .font(TagMasonDesign.smallCaption)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func libraryAnalysis(_ file: AudioFile) -> some View {
        let analysis = LibraryAnalyzer.analyze(viewModel.files)
        let issues = analysis.issuesByFile[file.id, default: []]
        if !issues.isEmpty || analysis.duplicateIDs.contains(file.id) {
            VStack(alignment: .leading, spacing: 8) {
                Text("LIBRARY ANALYSIS")
                    .font(TagMasonDesign.sectionHeader)
                    .foregroundStyle(TagMasonDesign.tertiaryText)
                ForEach(issues, id: \.self) { issue in
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(TagMasonDesign.orange)
                        .font(TagMasonDesign.smallCaption)
                }
                if analysis.duplicateIDs.contains(file.id) {
                    Label("Potential duplicate artist and title", systemImage: "square.on.square")
                        .foregroundStyle(TagMasonDesign.secondaryText)
                        .font(TagMasonDesign.smallCaption)
                }
            }
            .padding(.top, 2)
        }
    }

    private func mediaProperties(_ file: AudioFile) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Rectangle().fill(TagMasonDesign.border).frame(height: 1)
                .padding(.bottom, 5)
            Text("FILE PROPERTIES")
                .font(TagMasonDesign.sectionHeader)
                .foregroundStyle(TagMasonDesign.tertiaryText)
            propertyRow("Format", file.metadata.codec)
            propertyRow("Duration", file.durationDisplay)
            propertyRow("Bitrate", file.bitrateDisplay)
            propertyRow("Sample Rate", file.sampleRateDisplay)
            propertyRow("Channels", file.channelDisplay)
            propertyRow("File Size", file.fileSizeDisplay)
            if let created = file.metadata.creationDate {
                propertyRow("Created", created.formatted(date: .abbreviated, time: .shortened))
            }
            if let modified = file.metadata.modificationDate {
                propertyRow("Modified", modified.formatted(date: .abbreviated, time: .shortened))
            }
            propertyRow("Path", file.url.path)
                .textSelection(.enabled)
        }
    }

    private func binding(for field: MetadataField) -> Binding<String> {
        Binding(
            get: { drafts[field, default: ""] },
            set: { drafts[field] = $0 }
        )
    }

    private func prompt(for field: MetadataField) -> String {
        switch viewModel.aggregatedValue(for: field) {
        case .multiple: "Multiple Values"
        case .unavailable: ""
        case .value(let value): value.isEmpty ? "Not Set" : ""
        }
    }

    private func commit(_ field: MetadataField, fileIDs: Set<AudioFile.ID>) {
        let draft = drafts[field, default: ""]
        guard !draft.isEmpty else {
            refreshDraft(field)
            return
        }
        if viewModel.apply(value: draft, to: field, fileIDs: fileIDs) {
            refreshDraft(field)
        }
    }

    private func refreshDrafts() {
        for field in MetadataField.allCases { refreshDraft(field) }
    }

    private func refreshDraft(_ field: MetadataField) {
        switch viewModel.aggregatedValue(for: field) {
        case .value(let value): drafts[field] = value
        case .multiple, .unavailable: drafts[field] = ""
        }
    }
}
