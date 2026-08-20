import SwiftUI
import TagMasonCore

struct FilenameToTagSheet: View {
    let files: [AudioFile]
    let viewModel: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tools.filenameToTagPattern") private var savedPattern = FilenameToTagEngine.artistTitlePattern
    @State private var pattern = FilenameToTagEngine.artistTitlePattern
    @State private var didPreparePattern = false
    @State private var isApplyingAndSaving = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Artist & Title from Filename")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(TagMasonDesign.primaryText)
                Text("Parse text structures into physical file metadata tags with safety overrides.")
                    .font(TagMasonDesign.smallCaption)
                    .foregroundStyle(TagMasonDesign.secondaryText)
            }
            .padding(20)

            Rectangle().fill(TagMasonDesign.border).frame(height: 1)
            HStack(spacing: 16) {
                Text("PARSING PATTERN:")
                    .font(TagMasonDesign.sectionHeader)
                    .foregroundStyle(TagMasonDesign.secondaryText)
                patternButton("Artist - Title", FilenameToTagEngine.artistTitlePattern)
                patternButton("Track - Artist - Title", "%track% - %artist% - %title%")
                patternButton("Track - Title", "%track% - %title%")
                Text("Example: [Artist] - [Title].mp3")
                    .font(TagMasonDesign.smallCaption)
                    .foregroundStyle(TagMasonDesign.tertiaryText)
                Spacer()
            }
            .padding(12)
            .background(TagMasonDesign.toolbar)
            .overlay(alignment: .bottom) { Rectangle().fill(TagMasonDesign.border).frame(height: 1) }

            Table(previewRows) {
                TableColumn("Current Filename") { row in Text(row.filename) }
                    .width(min: 260, ideal: 300)
                TableColumn("Proposed Artist") { row in
                    Text(row.artist)
                }
                .width(min: 160, ideal: 190)
                TableColumn("Proposed Title") { row in
                    Text(row.title)
                }
                .width(min: 160, ideal: 190)
                TableColumn("Status") { row in
                    TagMasonBadge(text: row.isReady ? "Ready" : "No match", kind: row.isReady ? .success : .warning)
                }
                .width(min: 100, ideal: 130)
            }
            .font(TagMasonDesign.smallCaption)
            .scrollContentBackground(.hidden)
            .background(TagMasonDesign.canvas)
            Rectangle().fill(TagMasonDesign.border).frame(height: 1)

            HStack {
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(TagMasonDesign.red)
                        .lineLimit(2)
                } else {
                    Text("Total: \(previewRows.count) files  ·  Parsed: \(previewRows.count { $0.isReady }) ready  ·  Issues: \(previewRows.count { !$0.isReady }) failure")
                        .foregroundStyle(TagMasonDesign.secondaryText)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Apply Only") {
                    guard let plan else { return }
                    viewModel.applyMetadataPlan(plan, actionName: "Filename to Tag")
                    dismiss()
                }
                .disabled(!canApply)
                Button("Apply & Save") {
                    guard let plan else { return }
                    isApplyingAndSaving = true
                    viewModel.applyMetadataPlan(plan, actionName: "Artist and Title from Filename")
                    Task { @MainActor in
                        await viewModel.save()
                        isApplyingAndSaving = false
                        if viewModel.selectedDirtyCount == 0 { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canApply)
            }
            .font(TagMasonDesign.tableText)
            .padding(16)
            .background(TagMasonDesign.toolbar)
        }
        .background(TagMasonDesign.window)
        .foregroundStyle(TagMasonDesign.primaryText)
        .frame(minWidth: 800, minHeight: 560)
        .interactiveDismissDisabled(isApplyingAndSaving)
        .onAppear {
            guard !didPreparePattern else { return }
            pattern = FilenameToTagEngine.suggestedPattern(for: files) ?? savedPattern
            didPreparePattern = true
        }
        .onChange(of: pattern) { _, newValue in
            guard didPreparePattern else { return }
            savedPattern = newValue
        }
    }

    private var plan: [PlannedMetadataEdit]? {
        try? FilenameToTagEngine.plan(files: files, pattern: pattern)
    }

    private var errorMessage: String? {
        do {
            _ = try FilenameToTagEngine.plan(files: files, pattern: pattern)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var previewRows: [FilenameTagPreviewRow] {
        guard let plan else { return [] }
        return plan.map { edit in
            return FilenameTagPreviewRow(
                id: edit.id,
                filename: edit.fileURL.lastPathComponent,
                artist: edit.values[.artist] ?? "—",
                title: edit.values[.title] ?? "—"
            )
        }
    }

    private var canApply: Bool {
        plan != nil && !previewRows.isEmpty && !isApplyingAndSaving
    }

    @ViewBuilder
    private func patternButton(_ label: String, _ value: String) -> some View {
        if pattern == value {
            Button(label) { pattern = value }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } else {
            Button(label) { pattern = value }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

private struct FilenameTagPreviewRow: Identifiable {
    let id: URL
    let filename: String
    let artist: String
    let title: String
    var isReady: Bool { artist != "—" && title != "—" }
}
