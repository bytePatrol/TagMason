import AppKit
import SwiftUI
import TagMasonCore

struct MetadataLookupSheet: View {
    let files: [AudioFile]
    let viewModel: LibraryViewModel
    private let service: MetadataLookupService

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [MetadataLookupRow]
    @State private var lookupTask: Task<Void, Never>?
    @State private var completedCount = 0
    @State private var isLookingUp = false
    @State private var isApplyingAndSaving = false
    @State private var includeAlbum = true
    @State private var includeTrack = true
    @State private var includeYear = true
    @State private var includeGenre = true
    @State private var includeArtwork = true
    @State private var onlyFillMissing = true
    @State private var replaceExistingArtwork = false
    @State private var overrideTarget: MetadataLookupOverrideTarget?

    init(
        files: [AudioFile],
        viewModel: LibraryViewModel,
        service: MetadataLookupService = MetadataLookupService()
    ) {
        self.files = files
        self.viewModel = viewModel
        self.service = service
        _rows = State(initialValue: files.map(MetadataLookupRow.init(file:)))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(TagMasonDesign.border).frame(height: 1)
            HStack(spacing: 0) {
                settingsRail
                resultsTable
            }
            Rectangle().fill(TagMasonDesign.border).frame(height: 1)
            footer
        }
        .background(TagMasonDesign.window)
        .foregroundStyle(TagMasonDesign.primaryText)
        .frame(minWidth: 1_000, minHeight: 700)
        .interactiveDismissDisabled(isApplyingAndSaving)
        .onAppear { startLookup() }
        .onDisappear { lookupTask?.cancel() }
        .sheet(item: $overrideTarget) { target in
            ManualReleaseOverrideSheet(file: target.file, service: service) { match in
                useManualOverride(match, for: target.file.id)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Enrich Missing Metadata")
                    .font(.system(size: 16, weight: .bold))
                Text("Verify online catalog database matches before applying changes to your physical file tags.")
                    .font(TagMasonDesign.tableText)
                    .foregroundStyle(TagMasonDesign.secondaryText)
            }
            Spacer()
            if isLookingUp {
                Button("Stop", role: .cancel) { stopLookup() }
            } else {
                Button("Look Up Again") { startLookup() }
            }
        }
        .padding(20)
    }

    private var settingsRail: some View {
        VStack(alignment: .leading, spacing: 16) {
            TagMasonPanel {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("SEARCHING CATALOGS")
                            .font(TagMasonDesign.sectionHeader)
                            .foregroundStyle(TagMasonDesign.secondaryText)
                        Spacer()
                        Text(progressPercent)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(TagMasonDesign.accent)
                    }
                    ProgressView(value: Double(completedCount), total: Double(max(1, files.count)))
                        .progressViewStyle(.linear)
                    Text("\(completedCount) of \(files.count) searched")
                        .font(TagMasonDesign.smallCaption)
                        .foregroundStyle(TagMasonDesign.tertiaryText)
                }
                .padding(12)
            }

            Text("FIELDS TO ENRICH")
                .font(TagMasonDesign.sectionHeader)
                .foregroundStyle(TagMasonDesign.tertiaryText)
            VStack(alignment: .leading, spacing: 10) {
                lookupToggle("Album Title", isOn: $includeAlbum)
                lookupToggle("Track Number", isOn: $includeTrack)
                lookupToggle("Year", isOn: $includeYear)
                lookupToggle("Genre", isOn: $includeGenre)
                lookupToggle("Cover Art (Hi-Res)", isOn: $includeArtwork)
            }

            Text("STRATEGY")
                .font(TagMasonDesign.sectionHeader)
                .foregroundStyle(TagMasonDesign.tertiaryText)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 10) {
                lookupToggle("Only fill missing values", isOn: $onlyFillMissing)
                lookupToggle("Replace existing covers", isOn: $replaceExistingArtwork)
                    .disabled(!includeArtwork)
            }
            Spacer()
        }
        .padding(20)
        .frame(width: 280)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(TagMasonDesign.window)
        .overlay(alignment: .trailing) { Rectangle().fill(TagMasonDesign.border).frame(width: 1) }
    }

    private var progressPercent: String {
        guard !files.isEmpty else { return "0%" }
        return "\(Int((Double(completedCount) / Double(files.count) * 100).rounded()))%"
    }

    private func lookupToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.checkbox)
            .font(.system(size: 13))
            .foregroundStyle(TagMasonDesign.primaryText)
    }

    private var resultsTable: some View {
        Table(rows) {
            TableColumn("") { row in
                Toggle("Use match for \(row.file.filename)", isOn: inclusionBinding(for: row.id))
                    .labelsHidden()
                    .disabled(row.match == nil)
            }
            .width(28)
            TableColumn("Filename") { row in
                Text(row.file.filename).lineLimit(1)
            }
            .width(min: 170, ideal: 210)
            TableColumn("Catalog Match") { row in
                HStack(spacing: 8) {
                    Group {
                        if let match = row.match {
                            Text(match.title)
                                .fontWeight(.semibold)
                                .lineLimit(1)
                        } else {
                            Text(row.status)
                                .foregroundStyle(row.isFailure ? TagMasonDesign.red : TagMasonDesign.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .trailing, spacing: 4) {
                        HStack(spacing: 4) {
                            if row.isManualOverride {
                                TagMasonBadge(text: "Manual Match", kind: .manual)
                            } else if let confidence = row.match?.confidence {
                                TagMasonBadge(text: confidenceLabel(confidence), kind: confidenceKind(confidence))
                            }
                            if let url = row.match?.releaseURL ?? row.match?.recordingURL {
                                Button { NSWorkspace.shared.open(url) } label: {
                                    Image(systemName: "arrow.up.right.square")
                                }
                                .buttonStyle(.plain)
                                .help("Open this match on MusicBrainz")
                            }
                        }
                        Button(row.isManualOverride ? "Clear" : "Override") {
                            overrideTarget = MetadataLookupOverrideTarget(file: row.file)
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Override match for \(row.file.filename)")
                        .disabled(isLookingUp || isApplyingAndSaving)
                    }
                }
            }
            .width(min: 190, ideal: 230)
            TableColumn("Album") { row in
                Text(row.match?.album.nonempty ?? "—").lineLimit(1)
            }
            .width(min: 120, ideal: 150)
            TableColumn("Track") { row in
                Text(trackDisplay(row.match)).monospacedDigit()
            }
            .width(min: 55, ideal: 70)
            TableColumn("Year") { row in
                Text(row.match?.year.map(String.init) ?? "—").monospacedDigit()
            }
            .width(min: 50, ideal: 60)
            TableColumn("Genre") { row in
                Text(row.match?.genre.nonempty ?? "—").lineLimit(1)
            }
            .width(min: 95, ideal: 135)
            TableColumn("Cover") { row in
                if let artwork = row.match?.artwork, let image = NSImage(data: artwork.data) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .help("\(artwork.dimensionsDisplay), \(artwork.byteCountDisplay)")
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel("No cover found")
                }
            }
            .width(48)
        }
        .font(TagMasonDesign.tableText)
        .scrollContentBackground(.hidden)
        .background(TagMasonDesign.canvas)
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView("No Files Selected", systemImage: "music.note.list")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            summaryBadges
            Spacer()
            Button("Cancel", role: .cancel) {
                stopLookup()
                dismiss()
            }
            Button("Apply Only") {
                apply()
                dismiss()
            }
            .disabled(!canApply)
            Button("Apply & Save to Files") {
                isApplyingAndSaving = true
                apply()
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
        .background(TagMasonDesign.window)
        .padding(16)
    }

    private var summaryBadges: some View {
        HStack(spacing: 6) {
            Text("\(usableMatchCount) Matches usable")
                .foregroundStyle(TagMasonDesign.green)
                .fontWeight(.semibold)
            Text("·").foregroundStyle(TagMasonDesign.secondaryText)
            Text("\(reviewCount) Need manual review")
                .foregroundStyle(TagMasonDesign.orange)
                .fontWeight(.semibold)
            Text("·").foregroundStyle(TagMasonDesign.secondaryText)
            Text("\(noMatchCount) No match")
                .foregroundStyle(TagMasonDesign.red)
                .fontWeight(.semibold)
        }
        .font(TagMasonDesign.tableText)
    }

    private var usableMatchCount: Int { rows.count { ($0.match?.confidence ?? 0) >= 0.78 || $0.isManualOverride } }
    private var reviewCount: Int { rows.count { ($0.match?.confidence ?? 0) > 0 && ($0.match?.confidence ?? 0) < 0.78 } }
    private var noMatchCount: Int { rows.count { $0.match == nil && $0.status.hasPrefix("No catalog match") } }

    private var options: CatalogMetadataApplicationOptions {
        CatalogMetadataApplicationOptions(
            includeAlbum: includeAlbum,
            includeTrack: includeTrack,
            includeYear: includeYear,
            includeGenre: includeGenre,
            includeArtwork: includeArtwork,
            onlyFillMissing: onlyFillMissing,
            replaceExistingArtwork: replaceExistingArtwork
        )
    }

    private var selectedProposals: [CatalogMetadataProposal] {
        rows.compactMap { row in
            guard row.isIncluded, let match = row.match else { return nil }
            return CatalogMetadataProposal(fileURL: row.id, match: match)
        }
    }

    private var canApply: Bool {
        !selectedProposals.isEmpty && !isLookingUp && !isApplyingAndSaving
            && (includeAlbum || includeTrack || includeYear || includeGenre || includeArtwork)
    }

    private var summaryText: String {
        let matches = rows.count { $0.match != nil }
        let chosen = rows.count { $0.isIncluded && $0.match != nil }
        if isLookingUp { return "Searching the public catalog… this service limits requests to protect availability." }
        return "Found \(matches) match(es); \(chosen) selected. Cover availability and image rights vary by release."
    }

    private func inclusionBinding(for id: URL) -> Binding<Bool> {
        Binding {
            rows.first(where: { $0.id == id })?.isIncluded ?? false
        } set: { newValue in
            guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].match != nil else { return }
            rows[index].isIncluded = newValue
        }
    }

    private func trackDisplay(_ match: CatalogMetadataMatch?) -> String {
        guard let track = match?.trackNumber else { return "—" }
        return match?.totalTracks.map { "\(track)/\($0)" } ?? String(track)
    }

    private func confidenceLabel(_ confidence: Double) -> String {
        "\(Int((confidence * 100).rounded()))% match"
    }

    private func confidenceKind(_ confidence: Double) -> TagMasonBadge.Kind {
        if confidence >= 0.9 { return .success }
        if confidence >= 0.78 { return .warning }
        return .danger
    }

    private func apply() {
        viewModel.applyCatalogMetadata(proposals: selectedProposals, options: options)
    }

    private func useManualOverride(_ match: CatalogMetadataMatch, for fileID: URL) {
        guard let index = rows.firstIndex(where: { $0.id == fileID }) else { return }
        rows[index].match = match
        rows[index].isIncluded = true
        rows[index].isFailure = false
        rows[index].isManualOverride = true
        rows[index].status = "Manual override"
    }

    private func startLookup() {
        lookupTask?.cancel()
        completedCount = 0
        isLookingUp = true
        rows = files.map(MetadataLookupRow.init(file:))
        lookupTask = Task { @MainActor in
            for index in rows.indices {
                guard !Task.isCancelled else { break }
                rows[index].status = "Searching…"
                let file = rows[index].file
                let lookupIdentity = FilenameToTagEngine.lookupIdentity(for: file)
                do {
                    let match = try await service.lookup(
                        artist: lookupIdentity.artist,
                        title: lookupIdentity.title,
                        duration: file.metadata.duration
                    )
                    guard !Task.isCancelled else { break }
                    rows[index].match = match
                    rows[index].isIncluded = match.confidence >= 0.78
                    rows[index].isManualOverride = false
                    rows[index].status = "Matched"
                } catch is CancellationError {
                    break
                } catch MetadataLookupError.noConfidentMatch {
                    rows[index].status = "No catalog match — use Override"
                    rows[index].isFailure = false
                } catch {
                    rows[index].status = error.localizedDescription
                    rows[index].isFailure = true
                }
                completedCount += 1
            }
            isLookingUp = false
            lookupTask = nil
        }
    }

    private func stopLookup() {
        lookupTask?.cancel()
        lookupTask = nil
        isLookingUp = false
    }
}

private struct MetadataLookupRow: Identifiable {
    let file: AudioFile
    var match: CatalogMetadataMatch?
    var status: String
    var isIncluded: Bool
    var isFailure: Bool
    var isManualOverride: Bool

    init(file: AudioFile) {
        self.file = file
        self.match = nil
        self.status = "Waiting…"
        self.isIncluded = false
        self.isFailure = false
        self.isManualOverride = false
    }

    var id: URL { file.id }
}

private struct MetadataLookupOverrideTarget: Identifiable {
    let file: AudioFile
    var id: URL { file.id }
}

private struct ManualReleaseOverrideSheet: View {
    let file: AudioFile
    let service: MetadataLookupService
    let onUse: (CatalogMetadataMatch) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reference = ""
    @State private var match: CatalogMetadataMatch?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var lookupTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Override Catalog Match")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(TagMasonDesign.primaryText)
                Text("If the automatic search generated the wrong release, paste a direct MusicBrainz URL or release ID to enforce an exact match.")
                    .font(TagMasonDesign.tableText)
                    .foregroundStyle(TagMasonDesign.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .overlay(alignment: .bottom) { Rectangle().fill(TagMasonDesign.border).frame(height: 1) }

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("MUSICBRAINZ RELEASE URL OR ID")
                        .font(TagMasonDesign.sectionHeader)
                        .foregroundStyle(TagMasonDesign.secondaryText)
                    HStack(spacing: 8) {
                        TextField("https://musicbrainz.org/release/…", text: $reference)
                            .textFieldStyle(.plain)
                            .font(TagMasonDesign.tableText)
                            .foregroundStyle(TagMasonDesign.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(TagMasonDesign.canvas, in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(TagMasonDesign.border, lineWidth: 1)
                            }
                            .onSubmit { loadRelease() }
                        Button("Paste") {
                            if let clipboard = NSPasteboard.general.string(forType: .string) {
                                reference = clipboard.trimmingCharacters(in: .whitespacesAndNewlines)
                                match = nil
                                errorMessage = nil
                            }
                        }
                        Button("Load") { loadRelease() }
                            .disabled(reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
                    }
                }

                Group {
                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading the exact release and its cover art…")
                                .foregroundStyle(TagMasonDesign.secondaryText)
                        }
                        .frame(maxWidth: .infinity, minHeight: 150)
                    } else if let errorMessage {
                        ContentUnavailableView(
                            "Release Could Not Be Used",
                            systemImage: "exclamationmark.triangle",
                            description: Text(errorMessage)
                        )
                        .frame(maxWidth: .infinity, minHeight: 150)
                    } else if let match {
                        matchPreview(match)
                    } else {
                        ContentUnavailableView(
                            "Paste a Release Link",
                            systemImage: "link",
                            description: Text("The proposed metadata will appear here before you use it.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 150)
                    }
                }
                .frame(maxWidth: .infinity)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(TagMasonDesign.secondaryText)
                    Text("This replaces only the proposed metadata candidate for this specific review. Physical files are not altered until you finalize the changes in the main workspace view.")
                        .font(TagMasonDesign.smallCaption)
                        .foregroundStyle(TagMasonDesign.secondaryText)
                }
            }
            .padding(20)

            Rectangle().fill(TagMasonDesign.border).frame(height: 1)
            HStack {
                if let url = match?.releaseURL {
                    Link(destination: url) {
                        Label("Search on MusicBrainz Web", systemImage: "arrow.up.right")
                            .font(TagMasonDesign.smallCaption)
                    }
                } else {
                    Link(destination: URL(string: "https://musicbrainz.org")!) {
                        Label("Search on MusicBrainz Web", systemImage: "arrow.up.right")
                            .font(TagMasonDesign.smallCaption)
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Use This Release") {
                    guard let match else { return }
                    onUse(match)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(match == nil || isLoading)
            }
            .background(TagMasonDesign.toolbar)
            .padding(16)
        }
        .background(TagMasonDesign.window)
        .foregroundStyle(TagMasonDesign.primaryText)
        .frame(minWidth: 640, minHeight: 480)
        .onDisappear { lookupTask?.cancel() }
        .onChange(of: reference) { _, _ in
            if match != nil {
                match = nil
                errorMessage = nil
            }
        }
    }

    @ViewBuilder
    private func matchPreview(_ match: CatalogMetadataMatch) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if let artwork = match.artwork, let image = NSImage(data: artwork.data) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 42))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 72, height: 72)
            .background(TagMasonDesign.field, in: RoundedRectangle(cornerRadius: 4))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(TagMasonDesign.border, lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(match.title)
                        .font(.system(size: 14, weight: .bold))
                    TagMasonBadge(text: "SUCCESSFULLY RESOLVED", kind: .success)
                }
                Text("Artist: \(match.artist)")
                    .font(TagMasonDesign.tableText)
                    .foregroundStyle(TagMasonDesign.secondaryText)
                Text("Release Date: \(match.year.map(String.init) ?? "—")  ·  Track Count: \(match.totalTracks.map(String.init) ?? "—")  ·  Genre: \(match.genre.nonempty ?? "—")")
                    .font(TagMasonDesign.smallCaption)
                    .foregroundStyle(TagMasonDesign.tertiaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(TagMasonDesign.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(TagMasonDesign.border, lineWidth: 1)
        }
    }

    private func trackDisplay(_ match: CatalogMetadataMatch) -> String {
        guard let track = match.trackNumber else { return "—" }
        return match.totalTracks.map { "\(track)/\($0)" } ?? String(track)
    }

    private func loadRelease() {
        lookupTask?.cancel()
        match = nil
        errorMessage = nil
        isLoading = true
        let submittedReference = reference
        lookupTask = Task { @MainActor in
            do {
                let result = try await service.lookup(
                    releaseReference: submittedReference,
                    artist: file.metadata.artist,
                    title: file.metadata.title,
                    duration: file.metadata.duration
                )
                try Task.checkCancellation()
                match = result
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
            lookupTask = nil
        }
    }
}

private extension String {
    var nonempty: String? { isEmpty ? nil : self }
}
