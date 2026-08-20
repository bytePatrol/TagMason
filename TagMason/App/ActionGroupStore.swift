import Foundation
import TagMasonCore

@MainActor
@Observable
final class ActionGroupStore {
    private static let key = "actions.savedGroups"
    private let defaults: UserDefaults

    var groups: [SavedActionGroup] {
        didSet { persist() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([SavedActionGroup].self, from: data) {
            groups = saved
        } else {
            groups = [.cleanLibrary]
        }
    }

    @discardableResult
    func addGroup() -> SavedActionGroup.ID {
        let group = SavedActionGroup(name: "New Action Group", steps: [])
        groups.append(group)
        return group.id
    }

    @discardableResult
    func duplicate(_ id: SavedActionGroup.ID) -> SavedActionGroup.ID? {
        guard let group = groups.first(where: { $0.id == id }) else { return nil }
        let copy = SavedActionGroup(
            name: "\(group.name) Copy",
            steps: group.steps.map { SavedActionStep(recipe: $0.recipe) }
        )
        groups.append(copy)
        return copy.id
    }

    func delete(_ id: SavedActionGroup.ID) {
        groups.removeAll { $0.id == id }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(groups) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
