import SwiftUI

@main
struct TagMasonApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var applicationDelegate
    @State private var preferences = AppPreferences.shared

    var body: some Scene {
        Window("TagMason", id: "main") {
            LibraryView(preferences: preferences)
                .frame(minWidth: 980, minHeight: 560)
                .preferredColorScheme(preferences.appearance.colorScheme)
        }
        .defaultSize(width: 1_280, height: 760)
        .commands {
            LibraryCommands()
        }

        Settings {
            SettingsView(preferences: preferences)
        }
    }
}

@MainActor
final class AppTerminationGuard {
    static let shared = AppTerminationGuard()
    weak var viewModel: LibraryViewModel?
    private init() {}
}

final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    @MainActor private static var pendingOpenURLs: [URL] = []
    private var fallbackWindow: NSWindow?

    @MainActor
    static func consumePendingOpenURLs() -> [URL] {
        defer { pendingOpenURLs.removeAll() }
        return pendingOpenURLs
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { @MainActor [weak self] in
            self?.presentMainWindowIfNeeded()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        if let viewModel = AppTerminationGuard.shared.viewModel {
            viewModel.importURLs(urls)
        } else {
            Self.pendingOpenURLs.append(contentsOf: urls)
        }
    }

    @MainActor
    private func presentMainWindowIfNeeded() {
        let application = NSApplication.shared
        guard !application.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }

        let rootView = LibraryView(preferences: .shared)
            .frame(minWidth: 980, minHeight: 560)
            .preferredColorScheme(AppPreferences.shared.appearance.colorScheme)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_280, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "TagMason"
        window.contentViewController = NSHostingController(rootView: rootView)
        window.minSize = NSSize(width: 980, height: 560)
        window.center()
        window.makeKeyAndOrderFront(nil)
        fallbackWindow = window
        application.activate(ignoringOtherApps: true)
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let viewModel = AppTerminationGuard.shared.viewModel,
              viewModel.hasUnsavedChanges else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.messageText = "Save changes before quitting?"
        alert.informativeText = "\(viewModel.dirtyCount) file(s) have metadata changes that have not been written to disk."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task { @MainActor in
                await viewModel.saveAll()
                sender.reply(toApplicationShouldTerminate: !viewModel.hasUnsavedChanges)
            }
            return .terminateLater
        case .alertThirdButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}
