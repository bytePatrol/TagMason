import SwiftUI

struct SettingsView: View {
    @Bindable var preferences: AppPreferences

    var body: some View {
        TabView {
            Form {
                Section("Import") {
                    Toggle("Search folders recursively", isOn: $preferences.recurseFolders)
                    Toggle("Show hidden files", isOn: $preferences.showHiddenFiles)
                    Toggle("Remember the last opened folder", isOn: $preferences.rememberLastFolder)
                }
                Section("Safety") {
                    Toggle("Confirm before discarding pending changes", isOn: $preferences.confirmDestructiveOperations)
                }
                HStack {
                    Spacer()
                    Button("Restore Defaults") { preferences.restoreGeneralDefaults() }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("Batch Editing") {
                    Stepper("Default track-number padding: \(preferences.trackPadding)", value: $preferences.trackPadding, in: 1...6)
                    TextField("Illegal filename replacement", text: $preferences.replacementCharacter)
                        .onChange(of: preferences.replacementCharacter) { _, value in
                            if value.count > 1 { preferences.replacementCharacter = String(value.prefix(1)) }
                        }
                    Text("TagMason preserves unknown ID3 frames and the source tag version when saving.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Tags", systemImage: "tag") }

            Form {
                Picker("Appearance", selection: $preferences.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.label).tag(appearance)
                    }
                }
                .pickerStyle(.radioGroup)
            }
            .formStyle(.grouped)
            .tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }
        }
        .frame(width: 520, height: 350)
        .preferredColorScheme(preferences.appearance.colorScheme)
    }
}
