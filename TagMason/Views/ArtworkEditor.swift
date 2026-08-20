import AppKit
import SwiftUI
import TagMasonCore

struct ArtworkEditor: View {
    let viewModel: LibraryViewModel
    @State private var showingPreview = false
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            artworkWell
                .frame(width: 140, height: 140)

            HStack(spacing: 8) {
                Button("Find Cover") { viewModel.showArtworkPanel() }
                Button(selectionMayHaveArtwork ? "Replace" : "Add") { viewModel.showArtworkPanel() }
                Menu {
                    Button("Paste Artwork") { viewModel.pasteArtwork() }
                        .disabled(viewModel.selection.isEmpty || viewModel.isSaving)
                    Button("View Larger…") { showingPreview = true }
                        .disabled(sharedArtwork == nil)
                    Button("Copy Artwork") { viewModel.copyArtwork() }
                        .disabled(sharedArtwork == nil)
                    Button("Export Artwork…") { viewModel.exportArtwork() }
                        .disabled(sharedArtwork == nil)
                    Divider()
                    Button("Remove Artwork", role: .destructive) { viewModel.removeArtwork() }
                        .disabled(!selectionMayHaveArtwork)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .controlSize(.small)

            artworkDetails
        }
        .disabled(viewModel.isSaving)
        .sheet(isPresented: $showingPreview) {
            if let artwork = sharedArtwork {
                ArtworkPreview(artwork: artwork, isPresented: $showingPreview)
            }
        }
    }

    private var artworkWell: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(TagMasonDesign.field)

            switch viewModel.aggregatedArtwork {
            case .shared(let artwork, _):
                if let image = NSImage(data: artwork.data) {
                    Image(nsImage: image)
                        .resizable()
                        .antialiased(true)
                        .aspectRatio(contentMode: .fit)
                        .padding(5)
                        .accessibilityLabel("Album artwork")
                } else {
                    unavailableArtwork("Artwork cannot be previewed")
                }
            case .multiple:
                unavailableArtwork("Multiple Covers", systemImage: "photo.on.rectangle.angled")
            case .none:
                unavailableArtwork("Drop JPEG or PNG artwork here", systemImage: "photo.badge.plus")
            case .unavailable:
                unavailableArtwork("No Selection", systemImage: "photo")
            }

            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isDropTargeted ? TagMasonDesign.accent : TagMasonDesign.border,
                              style: StrokeStyle(lineWidth: isDropTargeted ? 3 : 1,
                                                 dash: isDropTargeted ? [7] : []))

            if viewModel.selectionHasPendingArtworkChange {
                Label("Modified", systemImage: "circle.fill")
                    .font(.caption2)
                    .foregroundStyle(TagMasonDesign.accent)
                    .padding(6)
                    .background(TagMasonDesign.window.opacity(0.85), in: Capsule())
                    .padding(7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if sharedArtwork != nil { showingPreview = true }
        }
        .contextMenu {
            Button("Add or Replace Artwork…") { viewModel.showArtworkPanel() }
            Button("Paste Artwork") { viewModel.pasteArtwork() }
            Button("Copy Artwork") { viewModel.copyArtwork() }
                .disabled(sharedArtwork == nil)
            Button("Export Artwork…") { viewModel.exportArtwork() }
                .disabled(sharedArtwork == nil)
            Divider()
            Button("Remove Artwork", role: .destructive) { viewModel.removeArtwork() }
                .disabled(!selectionMayHaveArtwork)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let imageURL = urls.first else { return false }
            let targetIDs = viewModel.selection
            Task { await viewModel.replaceArtwork(withContentsOf: imageURL, fileIDs: targetIDs) }
            return true
        } isTargeted: { isDropTargeted = $0 }
        .dropDestination(for: Data.self) { items, _ in
            guard let imageData = items.first else { return false }
            viewModel.replaceArtwork(with: imageData)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .help("Drop a JPEG or PNG file, or double-click to view larger")
    }

    @ViewBuilder
    private var artworkDetails: some View {
        switch viewModel.aggregatedArtwork {
        case .shared(let artwork, let count):
            HStack(spacing: 6) {
                Text(artwork.format.displayName)
                Text("•")
                Text(artwork.dimensionsDisplay)
                Text("•")
                Text(artwork.byteCountDisplay)
            }
            .font(TagMasonDesign.smallCaption)
            .foregroundStyle(TagMasonDesign.secondaryText)
            .lineLimit(1)
            if count > 1 {
                Text("\(count) embedded images; the front cover is shown")
                    .font(TagMasonDesign.smallCaption)
                    .foregroundStyle(TagMasonDesign.secondaryText)
            }
        case .multiple:
            Text("Selected files contain different artwork")
                .font(TagMasonDesign.smallCaption)
                .foregroundStyle(TagMasonDesign.secondaryText)
        case .none:
            Text("No embedded artwork")
                .font(TagMasonDesign.smallCaption)
                .foregroundStyle(TagMasonDesign.secondaryText)
        case .unavailable:
            EmptyView()
        }
    }

    private var sharedArtwork: EmbeddedArtwork? {
        guard case .shared(let artwork, _) = viewModel.aggregatedArtwork else { return nil }
        return artwork
    }

    private var selectionMayHaveArtwork: Bool {
        switch viewModel.aggregatedArtwork {
        case .shared, .multiple: true
        case .none, .unavailable: false
        }
    }

    private var primaryButtonTitle: String {
        selectionMayHaveArtwork ? "Replace…" : "Add…"
    }

    private func unavailableArtwork(_ text: String, systemImage: String = "exclamationmark.triangle") -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 32, weight: .light))
            Text(text)
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(TagMasonDesign.secondaryText)
        .padding()
    }
}

private struct ArtworkPreview: View {
    let artwork: EmbeddedArtwork
    @Binding var isPresented: Bool

    var body: some View {
        VStack(spacing: 16) {
            if let image = NSImage(data: artwork.data) {
                Image(nsImage: image)
                    .resizable()
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 640, maxHeight: 640)
                    .accessibilityLabel("Large album artwork preview")
            }
            Text("\(artwork.format.displayName) • \(artwork.dimensionsDisplay) • \(artwork.byteCountDisplay)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Done") { isPresented = false }
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(minWidth: 520, minHeight: 560)
    }
}
