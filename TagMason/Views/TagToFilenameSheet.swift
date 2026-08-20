import SwiftUI
import TagMasonCore

struct TagToFilenameSheet: View {
    let files: [AudioFile]
    let viewModel: LibraryViewModel
    let replacementCharacter: String
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tools.tagToFilenameTemplate") private var template = "%track% - %artist% - %title%"
    @State private var isApplying = false

    init(files: [AudioFile], viewModel: LibraryViewModel, replacementCharacter: String = "-") {
        self.files = files
        self.viewModel = viewModel
        self.replacementCharacter = replacementCharacter
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Tag → Filename")
                    .font(.title2.bold())
                Text("Build filenames from pending tag values. Each file's MP3 or MP4 extension is retained automatically.")
                    .foregroundStyle(.secondary)
                TextField("Filename template", text: $template)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                Text(FilenameToken.allCases.map(\.placeholder).joined(separator: "   "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(20)

            Divider()
            RenamePreviewTable(rows: preview ?? [])
            Divider()

            HStack {
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    Text("Files are renamed as one rollback-protected transaction.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Rename") {
                    guard let preview else { return }
                    isApplying = true
                    Task {
                        if await viewModel.renameFiles(preview, actionName: "Tag to Filename") { dismiss() }
                        isApplying = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canApply || isApplying)
            }
            .padding(16)
        }
        .frame(minWidth: 800, minHeight: 540)
        .interactiveDismissDisabled(isApplying)
    }

    private var preview: [FileRenamePreview]? {
        try? FilenameTemplateEngine.plan(
            files: files,
            template: template,
            illegalCharacterReplacement: replacementCharacter
        )
    }

    private var errorMessage: String? {
        do {
            let preview = try FilenameTemplateEngine.plan(
                files: files,
                template: template,
                illegalCharacterReplacement: replacementCharacter
            )
            return preview.compactMap(\.issue).first
        } catch {
            return error.localizedDescription
        }
    }

    private var canApply: Bool {
        guard let preview else { return false }
        return errorMessage == nil && preview.contains { $0.operation.isChange }
    }
}

struct RenamePreviewTable: View {
    let rows: [FileRenamePreview]

    var body: some View {
        Table(rows) {
            TableColumn("Current Filename") { row in
                Text(row.operation.source.lastPathComponent)
            }
            .width(min: 220, ideal: 300)
            TableColumn("New Filename") { row in
                Text(row.operation.destination.lastPathComponent)
            }
            .width(min: 220, ideal: 320)
            TableColumn("Status") { row in
                if let issue = row.issue {
                    Label(issue, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                } else if row.operation.isChange {
                    Label("Ready", systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                } else {
                    Text("Unchanged").foregroundStyle(.secondary)
                }
            }
            .width(min: 130, ideal: 220)
        }
    }
}
