import SwiftUI

/// Choisir les jeux à ajouter à Steam, parmi ceux trouvés sur le Mac ou à la main.
struct AddGamesView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let initial: [Candidate]
    @State private var list: [Candidate] = []
    @State private var chosen: Set<String> = []
    @State private var looking = true
    @State private var fill = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ajouter des jeux à Steam").font(.title2.bold())
            Text("Coche les jeux à ajouter. Tu peux corriger leur nom : c'est lui qui sert à trouver les images.")
                .foregroundStyle(.secondary)
            List {
                ForEach($list) { $item in
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(get: { chosen.contains(item.path) },
                                                 set: { if $0 { chosen.insert(item.path) } else { chosen.remove(item.path) } }))
                            .labelsHidden().accessibilityLabel(item.name)
                        FileIcon(path: item.path).frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            TextField("Nom", text: $item.name).textFieldStyle(.plain)
                            Text((item.path as NSString).deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .overlay {
                if looking, list.isEmpty { ProgressView("Recherche des jeux…") }
                else if list.isEmpty {
                    ContentUnavailableView("Aucun autre jeu trouvé", systemImage: "gamecontroller",
                                           description: Text("Choisis un jeu, ou le dossier où ils sont rangés."))
                }
            }
            HStack {
                Button("Choisir un jeu ou un dossier…", action: choose)
                if !list.isEmpty {
                    Button(chosen.count == list.count ? "Tout décocher" : "Tout cocher") {
                        chosen = chosen.count == list.count ? [] : Set(list.map(\.path))
                    }
                }
                Spacer()
                Toggle("Trouver les images", isOn: $fill).disabled(!library.hasKey)
                    .help(library.hasKey ? "Prend l'image la mieux notée pour chaque type" : "Il faut d'abord une clé SteamGridDB")
            }
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(chosen.count > 1 ? "Ajouter \(chosen.count) jeux" : "Ajouter") {
                    library.add(list.filter { chosen.contains($0.path) }, fill: fill)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(chosen.isEmpty || library.filling != nil || !library.canAdd)
            }
        }
        .padding(20)
        .frame(width: 620, height: 560)
        .task {
            merge(initial, check: true)
            let found = await library.suggestions()
            looking = false
            merge(found, check: false)
        }
    }

    private func merge(_ new: [Candidate], check: Bool) {
        let known = Set(library.games.map(\.path))
        for c in new where !known.contains(c.path) {
            if !list.contains(where: { $0.path == c.path }) { list.append(c) }
            if check { chosen.insert(c.path) }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Choisir"
        panel.message = "Choisis un ou plusieurs jeux, ou un dossier qui en contient."
        guard panel.runModal() == .OK else { return }
        let folders = panel.urls.filter { !GameFinder.isProgram($0) && $0.hasDirectoryPath }
        library.remember(folders: folders)
        merge(panel.urls.filter(GameFinder.isProgram).map(Candidate.init), check: true)
        merge(GameFinder.expand(folders), check: false)
    }
}

/// L'icône d'un fichier, lue une seule fois (pas à chaque lettre tapée).
private struct FileIcon: View {
    let path: String
    @State private var icon: NSImage?

    var body: some View {
        ZStack { if let icon { Image(nsImage: icon).resizable() } }
            .task(id: path) { icon = NSWorkspace.shared.icon(forFile: path) }
    }
}
