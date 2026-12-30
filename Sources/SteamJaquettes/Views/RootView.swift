import SwiftUI

struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(AddRequest.self) private var adding
    @State private var removing: Shortcut?
    @State private var renaming: Shortcut?
    @State private var newName = ""
    @State private var dropTarget = false

    var body: some View {
        @Bindable var library = library
        @Bindable var adding = adding
        NavigationSplitView {
            List(selection: $library.selection) {
                ForEach(library.games) { game in
                    GameRow(game: game).tag(game.id).contextMenu { menu(game) }
                }
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 360)
            .safeAreaInset(edge: .bottom) { footer }
        } detail: {
            VStack(spacing: 0) {
                Banners()
                if library.accounts.isEmpty {
                    ContentUnavailableView("Steam introuvable", systemImage: "questionmark.folder",
                                           description: Text("Ouvre Steam une première fois et connecte-toi : tes jeux apparaîtront ici."))
                } else if let error = library.loadError {
                    ContentUnavailableView("Impossible de lire tes jeux", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if let game = library.selected {
                    GameView(game: game).id(game.id)
                } else {
                    ContentUnavailableView {
                        Label("Aucun jeu pour l'instant", systemImage: "gamecontroller")
                    } description: {
                        Text("Ajoute tes jeux à Steam, puis choisis leurs images.\nTu peux aussi glisser une application dans cette fenêtre.")
                    } actions: {
                        Button("Ajouter des jeux…") { adding.isOpen = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Steam Jaquettes")
        .toolbar { toolbar }
        .dropDestination(for: URL.self) { urls, _ in
            let found = GameFinder.expand(urls)
            guard !found.isEmpty, library.canAdd else { return false }
            let known = Set(library.games.map(\.path))
            let new = found.filter { !known.contains($0.path) }
            guard !new.isEmpty else {
                library.notice = .init(text: found.count == 1 ? "« \(found[0].name) » est déjà dans Steam." : "Ces jeux sont déjà dans Steam.", isError: false)
                return true
            }
            adding.dropped = new
            adding.isOpen = true
            return true
        } isTargeted: { dropTarget = $0 }
        .overlay { if dropTarget { RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 3).padding(4).allowsHitTesting(false) } }
        .sheet(isPresented: $adding.isOpen, onDismiss: { adding.dropped = [] }) { AddGamesView(initial: adding.dropped) }
        .confirmationDialog("Retirer « \(removing?.name ?? "") » de Steam ?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { game in
            Button("Retirer de Steam", role: .destructive) { library.remove(game.id) }
        } message: { _ in Text("Le jeu disparaît de la bibliothèque Steam avec ses images. Le jeu lui-même reste sur ton Mac.") }
        .alert("Renommer dans Steam", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { game in
            TextField("Nom", text: $newName)
            Button("Renommer") { library.rename(game.id, to: newName) }
            Button("Annuler", role: .cancel) {}
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if library.accounts.count > 1 {
            ToolbarItem {
                Picker("Compte Steam", selection: Binding(get: { library.account?.id ?? "" }, set: { library.use(account: $0) })) {
                    ForEach(library.accounts) { Text($0.name).tag($0.id) }
                }
                .disabled(!library.canSwitchAccount)
            }
        }
        ToolbarItem {
            Button { library.fill() } label: { Label("Compléter toutes les images", systemImage: "wand.and.stars") }
                .help("Trouver une image pour tout ce qui manque, dans tous les jeux")
                .disabled(!library.hasKey || library.filling != nil || library.games.isEmpty)
        }
        ToolbarItem(placement: .primaryAction) {
            Button { adding.isOpen = true } label: { Label("Ajouter des jeux", systemImage: "plus") }
                .help("Ajouter des jeux à Steam")
                .disabled(!library.canAdd)
        }
    }

    private var footer: some View {
        let complete = library.games.filter { library.missing($0.id).isEmpty }.count
        return Text("\(library.games.count) \(library.games.count > 1 ? "jeux" : "jeu"), \(complete) avec toutes ses images")
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .opacity(library.games.isEmpty ? 0 : 1)
    }

    @ViewBuilder private func menu(_ game: Shortcut) -> some View {
        Button("Lancer") { library.launch(game) }.disabled(library.isWaiting(game.id))
        Button("Montrer dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: game.path)]) }
            .disabled(!game.fileExists)
        Divider()
        Button("Renommer…") { newName = game.name; renaming = game }
        Button("Retirer de Steam…", role: .destructive) { removing = game }
    }
}

private struct GameRow: View {
    @Environment(Library.self) private var library
    let game: Shortcut

    var body: some View {
        let art = library.art[game.id] ?? [:]
        HStack(spacing: 10) {
            Picture(art[.cover], side: 160)
                .frame(width: 34, height: 51)
                .clipShape(.rect(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 5) {
                Text(game.name).lineLimit(2)
                HStack(spacing: 4) {
                    ForEach(ArtKind.allCases) { kind in
                        Circle().fill(art[kind] == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.green)).frame(width: 7, height: 7)
                    }
                    if library.isWaiting(game.id) {
                        Text("en attente").font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(.vertical, 3)
        .help(ArtKind.allCases.map { "\($0.label) : \(art[$0] == nil ? "manque" : "oui")" }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(game.name), \(art.count) images sur 5")
    }
}

/// Ce qui se passe : remplissage en cours, Steam à redémarrer, message.
private struct Banners: View {
    @Environment(Library.self) private var library

    var body: some View {
        VStack(spacing: 8) {
            if let p = library.filling {
                banner(.blue) {
                    ProgressView(value: Double(p.done), total: Double(p.total)).frame(width: 120)
                    Text("Recherche des images : \(p.name) (\(p.done + 1) sur \(p.total))").lineLimit(1)
                    Spacer()
                    Button("Arrêter") { library.stopFilling() }
                }
            }
            if library.restarting {
                banner(.orange) { ProgressView().controlSize(.small); Text("Steam redémarre…"); Spacer() }
            } else if library.steamRunning, library.needsRestart || !library.pending.isEmpty {
                banner(.orange) {
                    Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.orange)
                    Text("Steam est ouvert. Redémarre-le pour y voir tes changements.")
                    Spacer()
                    Button("Redémarrer Steam") { library.restartSteam() }.disabled(library.filling != nil)
                }
            }
            if let n = library.notice {
                banner(n.isError ? .red : .green) {
                    Image(systemName: n.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(n.isError ? .red : .green)
                    Text(n.text).textSelection(.enabled).lineLimit(8)
                    Spacer()
                    Button { library.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Fermer")
                }
                .task(id: n) {
                    guard !n.isError else { return }
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { library.notice = nil }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, library.filling != nil || library.restarting || library.notice != nil || library.steamRunning && (library.needsRestart || !library.pending.isEmpty) ? 12 : 0)
    }

    private func banner(_ color: Color, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10, content: content).padding(.horizontal, 14).padding(.vertical, 10)
            .background(color.opacity(0.13), in: .rect(cornerRadius: 12))
    }
}
