import Foundation

public enum ActionRecipe: String, CaseIterable, Identifiable, Codable, Sendable {
    case trimText
    case collapseSpaces
    case removeLineBreaks
    case replaceUnderscores
    case titleCaseTitles
    case titleCaseArtists
    case lowercaseGenre
    case uppercaseISRC

    public var id: Self { self }

    public var label: String {
        return switch self {
        case .trimText: "Trim text fields"
        case .collapseSpaces: "Collapse repeated spaces"
        case .removeLineBreaks: "Remove line breaks"
        case .replaceUnderscores: "Replace underscores with spaces"
        case .titleCaseTitles: "Title Case titles"
        case .titleCaseArtists: "Title Case artists"
        case .lowercaseGenre: "lowercase genres"
        case .uppercaseISRC: "UPPERCASE ISRC"
        }
    }

    var targets: Set<TextFieldTarget> {
        let common: Set<TextFieldTarget> = [
            .title, .artist, .album, .albumArtist, .genre, .composer, .comment,
            .grouping, .publisher, .filename
        ]
        return switch self {
        case .trimText, .collapseSpaces, .removeLineBreaks, .replaceUnderscores: common
        case .titleCaseTitles: [.title]
        case .titleCaseArtists: [.artist, .albumArtist]
        case .lowercaseGenre: [.genre]
        case .uppercaseISRC: [.isrc]
        }
    }

    var operation: TextTransformOperation {
        switch self {
        case .trimText:
            .whitespace(WhitespaceOptions(trim: true, collapseSpaces: false, removeLineBreaks: false))
        case .collapseSpaces:
            .whitespace(WhitespaceOptions(trim: false, collapseSpaces: true, removeLineBreaks: false))
        case .removeLineBreaks:
            .whitespace(WhitespaceOptions(trim: false, collapseSpaces: false, removeLineBreaks: true))
        case .replaceUnderscores:
            .findReplace(find: "_", replacement: " ")
        case .titleCaseTitles: .changeCase(.titleCase)
        case .titleCaseArtists: .changeCase(.titleCase)
        case .lowercaseGenre: .changeCase(.lowercase)
        case .uppercaseISRC: .changeCase(.uppercase)
        }
    }
}

public struct SavedActionStep: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var recipe: ActionRecipe

    public init(id: UUID = UUID(), recipe: ActionRecipe) {
        self.id = id
        self.recipe = recipe
    }
}

public struct SavedActionGroup: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var steps: [SavedActionStep]

    public init(id: UUID = UUID(), name: String, steps: [SavedActionStep]) {
        self.id = id
        self.name = name
        self.steps = steps
    }

    public static let cleanLibrary = SavedActionGroup(
        name: "Clean Library",
        steps: [
            SavedActionStep(recipe: .trimText),
            SavedActionStep(recipe: .replaceUnderscores),
            SavedActionStep(recipe: .collapseSpaces),
            SavedActionStep(recipe: .titleCaseTitles)
        ]
    )
}

public enum ActionGroupEngine {
    public static func plan(files: [AudioFile], group: SavedActionGroup) throws -> TextTransformationPlan {
        guard !files.isEmpty else { throw MetadataToolError.noFiles }
        guard !group.steps.isEmpty else { return TextTransformationPlan(metadataEdits: [], filenameChanges: []) }

        var working = files
        for step in group.steps {
            let stepPlan = try TextTransformationEngine.plan(
                files: working,
                targets: step.recipe.targets,
                operation: step.recipe.operation
            )
            let edits = Dictionary(uniqueKeysWithValues: stepPlan.metadataEdits.map { ($0.id, $0.values) })
            let destinations = Dictionary(uniqueKeysWithValues: stepPlan.filenameChanges.map {
                ($0.operation.source, $0.operation.destination)
            })
            for index in working.indices {
                if let values = edits[working[index].id] {
                    for (field, value) in values {
                        working[index].apply(value.isEmpty ? .remove : .set(value), to: field)
                    }
                }
                if let destination = destinations[working[index].id] { working[index].move(to: destination) }
            }
        }

        var metadataEdits: [PlannedMetadataEdit] = []
        var renames: [FileRenameOperation] = []
        for (original, proposed) in zip(files, working) {
            var values: [MetadataField: String] = [:]
            for field in MetadataField.allCases {
                let before = original.metadata.value(for: field)
                let after = proposed.metadata.value(for: field)
                if before != after { values[field] = after }
            }
            if !values.isEmpty { metadataEdits.append(PlannedMetadataEdit(fileURL: original.url, values: values)) }
            if original.url != proposed.url {
                renames.append(FileRenameOperation(source: original.url, destination: proposed.url))
            }
        }
        return TextTransformationPlan(
            metadataEdits: metadataEdits,
            filenameChanges: FileRenamePlanner.preview(renames)
        )
    }
}
