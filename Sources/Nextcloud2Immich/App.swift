import SwiftUI
import AppKit

@main
struct Nextcloud2ImmichApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var config = Config.shared
    @StateObject private var importer = Importer.shared
    @StateObject private var updater = Updater.shared
    @StateObject private var ui = UIState.shared

    var body: some Scene {
        WindowGroup("Nextcloud2Immich") {
            ContentView()
                .environmentObject(config)
                .environmentObject(importer)
                .environmentObject(updater)
                .environmentObject(ui)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 920, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Einstellungen …") { UIState.shared.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                Button("Nach Updates suchen …") {
                    Task { await Updater.shared.check(userInitiated: true) }
                }
            }
        }
    }
}

@MainActor
final class UIState: ObservableObject {
    static let shared = UIState()
    @Published var showSettings = false
    @Published var showBrowser = false
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPaths.cleanTemp()
        Updater.shared.start()
        if !Config.shared.immichReady { UIState.shared.showSettings = true }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Importer.shared.stage == .running else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Übertragung läuft noch"
        alert.informativeText = "Wenn du jetzt beendest, wird die Übertragung abgebrochen. Bereits übertragene Fotos bleiben in Immich und werden beim nächsten Mal übersprungen."
        alert.addButton(withTitle: "Weiter übertragen")
        alert.addButton(withTitle: "Beenden")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
