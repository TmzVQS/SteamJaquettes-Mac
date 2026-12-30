import SwiftUI

@main
struct SteamJaquettesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = Library()
    @State private var adding = AddRequest()

    var body: some Scene {
        Window("Steam Jaquettes", id: "main") {
            RootView()
                .environment(library)
                .environment(adding)
                .frame(minWidth: 900, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(SelfUpdate.menuTitle) { SelfUpdate.checkNow() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Ajouter des jeux…") { adding.isOpen = true }
                    .keyboardShortcut("n")
                    .disabled(library.account == nil)
            }
        }
        Settings { SettingsView().environment(library) }
    }
}

/// La fenêtre d'ajout, qu'on ouvre depuis le menu, un bouton ou un glisser-déposer.
@Observable
final class AddRequest {
    var isOpen = false
    var dropped: [Candidate] = []
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Les builds de développement ne se mettent pas à jour.
        #if !DEBUG
        SelfUpdate.start(repo: "TmzVQS/SteamJaquettes-Mac")
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
