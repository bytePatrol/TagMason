import SwiftUI
import TagMasonCore

struct AutoNumberingSheet: View {
    let files: [AudioFile]
    let viewModel: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var startNumber = 1
    @State private var padding: Int
    @State private var assignTotal = true
    @State private var resetPerFolder = false
    @State private var assignDisc = false
    @State private var discNumber = 1

    init(files: [AudioFile], viewModel: LibraryViewModel, initialPadding: Int = 2) {
        self.files = files
        self.viewModel = viewModel
        _padding = State(initialValue: min(6, max(1, initialPadding)))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Auto Number Tracks")
                    .font(.title2.bold())
                Text("Numbers follow the current table order. Review every proposed value before applying it as one pending edit.")
                    .foregroundStyle(.secondary)

                HStack(spacing: 18) {
                    LabeledContent("Start") {
                        TextField("Start", value: $startNumber, format: .number)
                            .frame(width: 70)
                    }
                    LabeledContent("Padding") {
                        Stepper("\(padding) digits", value: $padding, in: 1...6)
                            .fixedSize()
                    }
                    Toggle("Assign total", isOn: $assignTotal)
                    Toggle("Reset per folder", isOn: $resetPerFolder)
                    Toggle("Set disc", isOn: $assignDisc)
                    if assignDisc {
                        TextField("Disc", value: $discNumber, format: .number)
                            .frame(width: 55)
                    }
                }
                .textFieldStyle(.roundedBorder)
            }
            .padding(20)

            Divider()

            Table(previewRows) {
                TableColumn("Filename") { row in Text(row.filename) }
                    .width(min: 180, ideal: 260)
                TableColumn("Current") { row in Text(row.current).monospacedDigit() }
                    .width(min: 80, ideal: 110)
                TableColumn("Proposed") { row in Text(row.proposed).monospacedDigit() }
                    .width(min: 90, ideal: 120)
                TableColumn("Disc") { row in Text(row.disc).monospacedDigit() }
                    .width(min: 60, ideal: 80)
            }
            .overlay {
                if previewRows.isEmpty && errorMessage == nil {
                    ContentUnavailableView("No Changes", systemImage: "number")
                }
            }

            Divider()
            footer
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    private var options: AutoNumberingOptions {
        AutoNumberingOptions(
            startNumber: startNumber,
            padding: padding,
            assignTotal: assignTotal,
            resetPerFolder: resetPerFolder,
            discNumber: assignDisc ? discNumber : nil
        )
    }

    private var plan: [PlannedMetadataEdit]? {
        try? AutoNumberingEngine.plan(files: files, options: options)
    }

    private var errorMessage: String? {
        do {
            _ = try AutoNumberingEngine.plan(files: files, options: options)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var previewRows: [NumberPreviewRow] {
        guard let plan else { return [] }
        let filesByURL = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        return plan.compactMap { edit in
            guard let file = filesByURL[edit.id] else { return nil }
            let track = edit.values[.trackNumber, default: ""]
            let total = edit.values[.totalTracks]
            return NumberPreviewRow(
                id: edit.id,
                filename: file.filename,
                current: file.trackDisplay,
                proposed: total.map { "\(track)/\($0)" } ?? track,
                disc: edit.values[.discNumber] ?? file.metadata.value(for: .discNumber)
            )
        }
    }

    private var footer: some View {
        HStack {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else {
                Text("\(files.count) selected file(s)")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
            Button("Apply") {
                guard let plan else { return }
                viewModel.applyMetadataPlan(plan, actionName: "Auto Number Tracks")
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(plan == nil || previewRows.isEmpty)
        }
        .padding(16)
    }
}

private struct NumberPreviewRow: Identifiable {
    let id: URL
    let filename: String
    let current: String
    let proposed: String
    let disc: String
}
