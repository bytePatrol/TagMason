import SwiftUI

private struct AddFilesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct AddFolderActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ClearLibraryActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct SaveActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct SaveAllActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct RevertActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct FocusSearchActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct ToggleInspectorActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct RemoveSelectionActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct RevealSelectionActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct AutoNumberActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct TagToFilenameActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct FilenameToTagActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct TextActionsActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct PlaybackActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct ActionGroupsActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct MetadataLookupActionKey: FocusedValueKey { typealias Value = () -> Void }

extension FocusedValues {
    var addFilesAction: (() -> Void)? {
        get { self[AddFilesActionKey.self] }
        set { self[AddFilesActionKey.self] = newValue }
    }

    var addFolderAction: (() -> Void)? {
        get { self[AddFolderActionKey.self] }
        set { self[AddFolderActionKey.self] = newValue }
    }

    var clearLibraryAction: (() -> Void)? {
        get { self[ClearLibraryActionKey.self] }
        set { self[ClearLibraryActionKey.self] = newValue }
    }

    var saveAction: (() -> Void)? {
        get { self[SaveActionKey.self] }
        set { self[SaveActionKey.self] = newValue }
    }

    var saveAllAction: (() -> Void)? {
        get { self[SaveAllActionKey.self] }
        set { self[SaveAllActionKey.self] = newValue }
    }

    var revertAction: (() -> Void)? {
        get { self[RevertActionKey.self] }
        set { self[RevertActionKey.self] = newValue }
    }

    var focusSearchAction: (() -> Void)? {
        get { self[FocusSearchActionKey.self] }
        set { self[FocusSearchActionKey.self] = newValue }
    }
    var toggleInspectorAction: (() -> Void)? {
        get { self[ToggleInspectorActionKey.self] }
        set { self[ToggleInspectorActionKey.self] = newValue }
    }
    var removeSelectionAction: (() -> Void)? {
        get { self[RemoveSelectionActionKey.self] }
        set { self[RemoveSelectionActionKey.self] = newValue }
    }
    var revealSelectionAction: (() -> Void)? {
        get { self[RevealSelectionActionKey.self] }
        set { self[RevealSelectionActionKey.self] = newValue }
    }
    var autoNumberAction: (() -> Void)? {
        get { self[AutoNumberActionKey.self] }
        set { self[AutoNumberActionKey.self] = newValue }
    }
    var tagToFilenameAction: (() -> Void)? {
        get { self[TagToFilenameActionKey.self] }
        set { self[TagToFilenameActionKey.self] = newValue }
    }
    var filenameToTagAction: (() -> Void)? {
        get { self[FilenameToTagActionKey.self] }
        set { self[FilenameToTagActionKey.self] = newValue }
    }
    var textActionsAction: (() -> Void)? {
        get { self[TextActionsActionKey.self] }
        set { self[TextActionsActionKey.self] = newValue }
    }
    var playbackAction: (() -> Void)? {
        get { self[PlaybackActionKey.self] }
        set { self[PlaybackActionKey.self] = newValue }
    }
    var actionGroupsAction: (() -> Void)? {
        get { self[ActionGroupsActionKey.self] }
        set { self[ActionGroupsActionKey.self] = newValue }
    }
    var metadataLookupAction: (() -> Void)? {
        get { self[MetadataLookupActionKey.self] }
        set { self[MetadataLookupActionKey.self] = newValue }
    }
}

struct LibraryCommands: Commands {
    @FocusedValue(\.addFilesAction) private var addFiles
    @FocusedValue(\.addFolderAction) private var addFolder
    @FocusedValue(\.clearLibraryAction) private var clearLibrary
    @FocusedValue(\.saveAction) private var save
    @FocusedValue(\.saveAllAction) private var saveAll
    @FocusedValue(\.revertAction) private var revert
    @FocusedValue(\.focusSearchAction) private var focusSearch
    @FocusedValue(\.toggleInspectorAction) private var toggleInspector
    @FocusedValue(\.removeSelectionAction) private var removeSelection
    @FocusedValue(\.revealSelectionAction) private var revealSelection
    @FocusedValue(\.autoNumberAction) private var autoNumber
    @FocusedValue(\.tagToFilenameAction) private var tagToFilename
    @FocusedValue(\.filenameToTagAction) private var filenameToTag
    @FocusedValue(\.textActionsAction) private var textActions
    @FocusedValue(\.playbackAction) private var playback
    @FocusedValue(\.actionGroupsAction) private var actionGroups
    @FocusedValue(\.metadataLookupAction) private var metadataLookup

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Files…") { addFiles?() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(addFiles == nil)

            Button("Add Folder…") { addFolder?() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(addFolder == nil)

            Divider()

            Button("Clear Library") { clearLibrary?() }
                .disabled(clearLibrary == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") { save?() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(save == nil)

            Button("Save All") { saveAll?() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(saveAll == nil)

            Button("Revert Pending Changes") { revert?() }
                .disabled(revert == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button("Remove from List") { removeSelection?() }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(removeSelection == nil)
        }

        CommandGroup(after: .sidebar) {
            Button("Search") { focusSearch?() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(focusSearch == nil)

            Button("Show Inspector") { toggleInspector?() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(toggleInspector == nil)

            Button("Reveal in Finder") { revealSelection?() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(revealSelection == nil)
        }

        CommandMenu("Tools") {
            Button("Look Up Missing Metadata…") { metadataLookup?() }
                .keyboardShortcut("l", modifiers: [.command, .control])
                .disabled(metadataLookup == nil)
            Divider()
            Button("Auto Number…") { autoNumber?() }
                .keyboardShortcut("n", modifiers: [.command, .control])
                .disabled(autoNumber == nil)
            Divider()
            Button("Tag → Filename…") { tagToFilename?() }
                .disabled(tagToFilename == nil)
            Button("Artist – Title from Filename…") { filenameToTag?() }
                .disabled(filenameToTag == nil)
            Divider()
            Button("Text Actions…") { textActions?() }
                .keyboardShortcut("t", modifiers: [.command, .control])
                .disabled(textActions == nil)
            Button("Action Groups…") { actionGroups?() }
                .keyboardShortcut("g", modifiers: [.command, .control])
                .disabled(actionGroups == nil)
        }

        CommandMenu("Playback") {
            Button("Play/Pause Preview") { playback?() }
                .keyboardShortcut(.space, modifiers: .option)
                .disabled(playback == nil)
        }
    }
}
