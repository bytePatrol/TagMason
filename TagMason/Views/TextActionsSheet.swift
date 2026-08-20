import SwiftUI
import TagMasonCore

struct TextActionsSheet: View {
    let files: [AudioFile]
    let viewModel: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode = TextActionMode.findReplace
    @State private var targets: Set<TextFieldTarget> = [.title]
    @State private var findText = ""
    @State private var replacementText = ""
    @State private var caseStyle = TextCaseStyle.titleCase
    @State private var whitespace = WhitespaceOptions()
    @State private var isApplying = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Text Actions")
                    .font(.title2.bold())
                Picker("Action", selection: $mode) {
                    ForEach(TextActionMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                controls

                VStack(alignment: .leading, spacing: 6) {
                    Text("Apply to")
                        .font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], spacing: 7) {
                        ForEach(TextFieldTarget.allCases) { target in
                            Toggle(target.label, isOn: targetBinding(target))
                                .toggleStyle(.checkbox)
                        }
                    }
                }
            }
            .padding(20)

            Divider()
            Table(previewRows) {
                TableColumn("Filename") { row in Text(row.filename) }
                    .width(min: 150, ideal: 210)
                TableColumn("Field") { row in Text(row.field) }
                    .width(min: 90, ideal: 110)
                TableColumn("Current") { row in Text(row.current).lineLimit(2) }
                    .width(min: 170, ideal: 240)
                TableColumn("Proposed") { row in Text(row.proposed).lineLimit(2) }
                    .width(min: 170, ideal: 240)
                TableColumn("Status") { row in
                    if let issue = row.issue {
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    } else {
                        Image(systemName: "checkmark.circle")
                            .foregroundStyle(.green)
                            .accessibilityLabel("Ready")
                    }
                }
                .width(min: 55, ideal: 140)
            }
            .overlay {
                if previewRows.isEmpty && errorMessage == nil {
                    ContentUnavailableView("No Matching Changes", systemImage: "wand.and.stars")
                }
            }
            Divider()

            HStack {
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    Text("Metadata stays pending; filename changes use the safe rename transaction.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Apply") {
                    guard let plan else { return }
                    isApplying = true
                    Task {
                        if await viewModel.applyTextTransformation(plan) { dismiss() }
                        isApplying = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canApply || isApplying)
            }
            .padding(16)
        }
        .frame(minWidth: 940, minHeight: 610)
        .interactiveDismissDisabled(isApplying)
    }

    @ViewBuilder
    private var controls: some View {
        switch mode {
        case .findReplace:
            HStack {
                TextField("Find", text: $findText)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                TextField("Replace with", text: $replacementText)
            }
            .textFieldStyle(.roundedBorder)
        case .caseConversion:
            Picker("Case", selection: $caseStyle) {
                ForEach(TextCaseStyle.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
        case .whitespace:
            HStack(spacing: 18) {
                Toggle("Trim beginning and end", isOn: $whitespace.trim)
                Toggle("Collapse repeated spaces", isOn: $whitespace.collapseSpaces)
                Toggle("Remove line breaks", isOn: $whitespace.removeLineBreaks)
            }
            .toggleStyle(.checkbox)
        }
    }

    private var operation: TextTransformOperation {
        switch mode {
        case .findReplace: .findReplace(find: findText, replacement: replacementText)
        case .caseConversion: .changeCase(caseStyle)
        case .whitespace: .whitespace(whitespace)
        }
    }

    private var plan: TextTransformationPlan? {
        try? TextTransformationEngine.plan(files: files, targets: targets, operation: operation)
    }

    private var errorMessage: String? {
        do {
            let plan = try TextTransformationEngine.plan(files: files, targets: targets, operation: operation)
            return plan.filenameChanges.compactMap(\.issue).first
        } catch {
            return error.localizedDescription
        }
    }

    private var previewRows: [TextActionPreviewRow] {
        guard let plan else { return [] }
        let filesByURL = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        var rows: [TextActionPreviewRow] = []
        for edit in plan.metadataEdits {
            guard let file = filesByURL[edit.id] else { continue }
            for field in MetadataField.allCases {
                guard let proposed = edit.values[field] else { continue }
                rows.append(TextActionPreviewRow(
                    id: "\(edit.id.path)#\(field.rawValue)",
                    filename: file.filename,
                    field: field.label,
                    current: file.metadata.value(for: field),
                    proposed: proposed.isEmpty ? "Remove value" : proposed,
                    issue: nil
                ))
            }
        }
        rows.append(contentsOf: plan.filenameChanges.map { preview in
            TextActionPreviewRow(
                id: preview.id.path + "#filename",
                filename: preview.operation.source.lastPathComponent,
                field: "Filename",
                current: preview.operation.source.lastPathComponent,
                proposed: preview.operation.destination.lastPathComponent,
                issue: preview.issue
            )
        })
        return rows
    }

    private var canApply: Bool {
        guard plan != nil, !previewRows.isEmpty else { return false }
        return errorMessage == nil
    }

    private func targetBinding(_ target: TextFieldTarget) -> Binding<Bool> {
        Binding(
            get: { targets.contains(target) },
            set: { enabled in
                if enabled { targets.insert(target) } else { targets.remove(target) }
            }
        )
    }
}

private enum TextActionMode: String, CaseIterable, Identifiable {
    case findReplace
    case caseConversion
    case whitespace

    var id: Self { self }
    var label: String {
        switch self {
        case .findReplace: "Find & Replace"
        case .caseConversion: "Case Conversion"
        case .whitespace: "Whitespace"
        }
    }
}

private struct TextActionPreviewRow: Identifiable {
    let id: String
    let filename: String
    let field: String
    let current: String
    let proposed: String
    let issue: String?
}
