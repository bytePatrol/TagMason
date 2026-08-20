import SwiftUI
import TagMasonCore

struct ActionGroupsSheet: View {
    let files: [AudioFile]
    let viewModel: LibraryViewModel
    @Bindable var store: ActionGroupStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: SavedActionGroup.ID?
    @State private var isApplying = false

    init(files: [AudioFile], viewModel: LibraryViewModel, store: ActionGroupStore) {
        self.files = files
        self.viewModel = viewModel
        self.store = store
        _selection = State(initialValue: store.groups.first?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Action Groups").font(.title2.bold())
                    Text("Build reusable cleanup sequences and preview the combined result.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            Divider()

            HSplitView {
                groupList.frame(minWidth: 210, idealWidth: 240, maxWidth: 290)
                if let index = selectedIndex {
                    groupEditor(index: index).frame(minWidth: 650)
                } else {
                    ContentUnavailableView("No Action Group", systemImage: "square.stack.3d.up")
                        .frame(minWidth: 650)
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 940, minHeight: 620)
        .interactiveDismissDisabled(isApplying)
    }

    private var groupList: some View {
        VStack(spacing: 0) {
            List(store.groups, selection: $selection) { group in
                Text(group.name).tag(group.id)
            }
            HStack {
                Button { selection = store.addGroup() } label: { Image(systemName: "plus") }
                    .help("New action group")
                Button {
                    guard let selection else { return }
                    self.selection = store.duplicate(selection)
                } label: { Image(systemName: "plus.square.on.square") }
                    .disabled(selection == nil)
                    .help("Duplicate action group")
                Button(role: .destructive) {
                    guard let selection else { return }
                    store.delete(selection)
                    self.selection = store.groups.first?.id
                } label: { Image(systemName: "minus") }
                    .disabled(selection == nil)
                    .help("Delete action group")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
    }

    private func groupEditor(index: Int) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Group name", text: bindingForName(index))
                    .font(.headline)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Text("Steps").font(.headline)
                    Spacer()
                    Menu("Add Step", systemImage: "plus") {
                        ForEach(ActionRecipe.allCases) { recipe in
                            Button(recipe.label) {
                                store.groups[index].steps.append(SavedActionStep(recipe: recipe))
                            }
                        }
                    }
                }
            }
            .padding(16)

            List {
                ForEach(Array(store.groups[index].steps.enumerated()), id: \.element.id) { offset, step in
                    HStack {
                        Text("\(offset + 1)").foregroundStyle(.secondary).monospacedDigit()
                        Picker("Action", selection: bindingForRecipe(group: index, stepID: step.id)) {
                            ForEach(ActionRecipe.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        Spacer()
                        Button { moveStep(group: index, from: offset, by: -1) } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(offset == 0)
                        Button { moveStep(group: index, from: offset, by: 1) } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(offset == store.groups[index].steps.count - 1)
                        Button(role: .destructive) {
                            store.groups[index].steps.removeAll { $0.id == step.id }
                        } label: { Image(systemName: "trash") }
                    }
                    .buttonStyle(.borderless)
                }
            }
            .frame(minHeight: 170, idealHeight: 220)

            Divider()
            Table(previewRows) {
                TableColumn("Filename") { Text($0.filename) }.width(min: 150, ideal: 220)
                TableColumn("Proposed Changes") { Text($0.summary).lineLimit(2) }
                    .width(min: 360, ideal: 520)
            }
            .overlay {
                if previewRows.isEmpty {
                    ContentUnavailableView("No Matching Changes", systemImage: "checkmark.circle")
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else {
                Text("All metadata changes remain pending until Save; filename changes use safe rollback.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
            Button("Run Group") {
                guard let plan else { return }
                isApplying = true
                Task {
                    if await viewModel.applyTextTransformation(plan) { dismiss() }
                    isApplying = false
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(plan == nil || previewRows.isEmpty || errorMessage != nil || isApplying)
        }
        .padding(16)
    }

    private var selectedIndex: Int? {
        guard let selection else { return nil }
        return store.groups.firstIndex { $0.id == selection }
    }

    private var selectedGroup: SavedActionGroup? {
        guard let index = selectedIndex else { return nil }
        return store.groups[index]
    }

    private var plan: TextTransformationPlan? {
        guard let selectedGroup else { return nil }
        return try? ActionGroupEngine.plan(files: files, group: selectedGroup)
    }

    private var errorMessage: String? {
        guard let selectedGroup else { return nil }
        do {
            let plan = try ActionGroupEngine.plan(files: files, group: selectedGroup)
            return plan.filenameChanges.compactMap(\.issue).first
        } catch {
            return error.localizedDescription
        }
    }

    private var previewRows: [ActionGroupPreviewRow] {
        guard let plan else { return [] }
        let filesByID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        var summaries: [AudioFile.ID: [String]] = [:]
        for edit in plan.metadataEdits {
            for (field, value) in edit.values {
                summaries[edit.id, default: []].append("\(field.label): \(value.isEmpty ? "Remove" : value)")
            }
        }
        for rename in plan.filenameChanges {
            summaries[rename.id, default: []].append("Filename: \(rename.operation.destination.lastPathComponent)")
        }
        return summaries.compactMap { id, changes in
            guard let file = filesByID[id] else { return nil }
            return ActionGroupPreviewRow(id: id, filename: file.filename, summary: changes.sorted().joined(separator: "  •  "))
        }.sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
    }

    private func bindingForName(_ index: Int) -> Binding<String> {
        Binding(get: { store.groups[index].name }, set: { store.groups[index].name = $0 })
    }

    private func bindingForRecipe(group: Int, stepID: UUID) -> Binding<ActionRecipe> {
        Binding(
            get: { store.groups[group].steps.first(where: { $0.id == stepID })?.recipe ?? .trimText },
            set: { recipe in
                guard let index = store.groups[group].steps.firstIndex(where: { $0.id == stepID }) else { return }
                store.groups[group].steps[index].recipe = recipe
            }
        )
    }

    private func moveStep(group: Int, from: Int, by delta: Int) {
        let destination = from + delta
        guard store.groups[group].steps.indices.contains(destination) else { return }
        store.groups[group].steps.swapAt(from, destination)
    }
}

private struct ActionGroupPreviewRow: Identifiable {
    let id: URL
    let filename: String
    let summary: String
}
