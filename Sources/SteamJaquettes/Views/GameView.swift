import SwiftUI
import UniformTypeIdentifiers

/// La page d'un jeu : aperçu comme dans Steam, puis les images proposées.
struct GameView: View {
    @Environment(Library.self) private var library
    let game: Shortcut
    @State private var kind = ArtKind.cover
    @State private var importing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Preview(game: game, kind: $kind)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Picker("Image", selection: $kind) {
                            ForEach(ArtKind.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        Spacer()
                        actions
                    }
                    Text(kind.help).font(.callout).foregroundStyle(.secondary)
                    if library.hasKey { Proposals(game: game, kind: kind) } else { KeyCard() }
                }
            }
            .padding(20)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            library.apply(file: url, to: game.id, kind)
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
    }

    private var actions: some View {
        Menu {
            Button("Choisir une image sur le Mac…") { importing = true }
            if kind == .icon {
                Button("Prendre l'icône du jeu") {
                    if !library.useOwnIcon(game.id), library.notice == nil {
                        library.notice = .init(text: "Le fichier du jeu est introuvable : son icône ne peut pas être lue.", isError: true)
                    }
                }
            }
            Divider()
            Button("Retirer l'image actuelle", role: .destructive) { library.removeArt(game.id, kind) }
                .disabled(library.art[game.id]?[kind] == nil)
        } label: { Label("Autres choix", systemImage: "ellipsis.circle") }
            .fixedSize()
    }
}

/// Couverture, arrière-plan avec le logo, grande couverture et icône. Un clic
/// choisit le type d'image à changer ; une image glissée dessus est appliquée.
private struct Preview: View {
    @Environment(Library.self) private var library
    let game: Shortcut
    @Binding var kind: ArtKind

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                slot(.cover) { Picture(art[.cover], side: 700, placeholder: "Couverture\nmanquante") }.frame(width: 160)
                ZStack(alignment: .leading) {
                    slot(.hero) { Picture(art[.hero], side: 1900, placeholder: art[.logo] == nil ? "Arrière-plan manquant" : "") }
                    if let logo = art[.logo] {
                        Picture(logo, side: 900, fills: false)
                            .frame(maxWidth: 260, maxHeight: 130, alignment: .leading)
                            .padding(.leading, 28)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: 240)
            HStack(spacing: 12) {
                slot(.wide) { Picture(art[.wide], side: 500, placeholder: "Grande couverture\nmanquante") }.frame(width: 160, height: 75)
                slot(.icon) { Picture(art[.icon], side: 256, fills: false, placeholder: "Icône\nmanquante") }.frame(width: 75, height: 75)
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.name).font(.title2.bold()).lineLimit(2)
                    if game.fileExists {
                        Text((game.path as NSString).lastPathComponent).foregroundStyle(.secondary)
                    } else {
                        Label("Fichier introuvable (disque débranché ?)", systemImage: "externaldrive.badge.questionmark").foregroundStyle(.orange)
                    }
                }
                Spacer()
                Button { library.fill(only: [game.id]) } label: { Label("Compléter les images", systemImage: "wand.and.stars") }
                    .buttonStyle(.borderedProminent)
                    .disabled(!library.hasKey || library.filling != nil || library.missing(game.id).isEmpty)
            }
        }
    }

    private var art: [ArtKind: Library.Art] { library.art[game.id] ?? [:] }

    private func slot(_ k: ArtKind, @ViewBuilder _ content: () -> some View) -> some View {
        Button { kind = k } label: {
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(kind == k ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), lineWidth: kind == k ? 3 : 1) }
                .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return false }
            library.apply(file: url, to: game.id, k)
            return true
        }
        .help("\(k.label) : \(k.help)")
        .accessibilityLabel(k.label)
    }
}

/// Les images de SteamGridDB pour ce jeu, et le choix du jeu si ce n'est pas le bon.
private struct Proposals: View {
    @Environment(Library.self) private var library
    let game: Shortcut
    let kind: ArtKind
    @State private var term = ""
    @State private var results: [SteamGridDB.Game]?
    @State private var searching = false
    @State private var pictures: [SteamGridDB.Picture] = []
    @State private var page = 0
    @State private var more = false
    @State private var loading = false
    @State private var error: String?
    @State private var attempt = 0

    private struct Request: Hashable { var game: Int?; var kind: ArtKind; var page: Int; var attempt: Int; var key: String }

    var body: some View {
        let match = library.match(game.id)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Nom du jeu à chercher", text: $term).textFieldStyle(.roundedBorder).frame(maxWidth: 320).onSubmit(search)
                Button("Chercher", action: search).disabled(term.trimmingCharacters(in: .whitespaces).isEmpty || searching)
                if searching { ProgressView().controlSize(.small) }
                Spacer()
                if let match {
                    Text("Images de")
                        .foregroundStyle(.secondary)
                    Link(match.name, destination: URL(string: "https://www.steamgriddb.com/game/\(match.id)")!).lineLimit(1)
                }
            }
            if let results { choices(results, current: match?.id) }
            if let error {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    Button("Réessayer") { attempt += 1 }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: size.width), spacing: 12)], spacing: 12) {
                ForEach(pictures) { tile($0) }
            }
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
            else if error == nil, pictures.isEmpty, match != nil {
                Text("Aucune image de ce type pour ce jeu.").foregroundStyle(.secondary)
            } else if more {
                Button("Plus d'images") { page += 1 }.frame(maxWidth: .infinity)
            }
        }
        .onAppear { if term.isEmpty { term = SteamGridDB.searchTerm(game.name) } }
        .onChange(of: kind) { pictures = []; page = 0; more = false }
        .onChange(of: match?.id) { pictures = []; page = 0; more = false }
        .task(id: Request(game: match?.id, kind: kind, page: page, attempt: attempt, key: library.config.apiKey)) { await load(match?.id) }
    }

    private func choices(_ list: [SteamGridDB.Game], current: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if list.isEmpty { Text("Aucun résultat : essaie un nom plus court, ou en anglais.").foregroundStyle(.secondary).padding(6) }
            ForEach(list.prefix(10)) { g in
                Button { library.setMatch(game.id, g); results = nil } label: {
                    HStack {
                        Image(systemName: "checkmark").opacity(g.id == current ? 1 : 0)
                        Text(g.name)
                        if let year = g.year { Text(String(year)).foregroundStyle(.secondary) }
                        Spacer()
                    }
                    .padding(6).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }

    private var size: CGSize {
        switch kind {
        case .cover: CGSize(width: 130, height: 195)
        case .wide: CGSize(width: 230, height: 108)
        case .hero: CGSize(width: 310, height: 100)
        case .logo: CGSize(width: 210, height: 105)
        case .icon: CGSize(width: 84, height: 84)
        }
    }

    private func tile(_ p: SteamGridDB.Picture) -> some View {
        PictureTile(picture: p, cropped: kind != .logo && kind != .icon) { library.apply(p, to: game.id, kind) }
            .frame(height: size.height)
            .disabled(library.saving.contains(.init(appid: game.id, kind: kind)))
    }

    private func search() {
        let wanted = term
        guard !searching, !wanted.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searching = true
        Task {
            defer { searching = false }
            do { results = try await SteamGridDB.search(wanted, key: library.config.apiKey); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }

    private func load(_ id: Int?) async {
        error = nil
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            guard let id else {
                // Premier passage : trouver le jeu d'après son nom.
                let term = SteamGridDB.searchTerm(game.name)
                let found = try await SteamGridDB.search(term, key: library.config.apiKey)
                try Task.checkCancellation()
                if let best = SteamGridDB.best(found, for: term) { library.setMatch(game.id, best) } else { results = [] }
                return
            }
            let list = try await SteamGridDB.pictures(game: id, kind: kind, page: page, key: library.config.apiKey)
            try Task.checkCancellation()
            pictures += list.filter { new in !pictures.contains { $0.id == new.id } }
            more = list.count >= SteamGridDB.pageSize
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

private struct PictureTile: View {
    let picture: SteamGridDB.Picture
    let cropped: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Picture(url: picture.thumb, fills: cropped)
                .padding(cropped ? 0 : 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary.opacity(0.5))
                .clipShape(.rect(cornerRadius: 10))
                .overlay { if hovering { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 3) } }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(picture.width ?? 0)×\(picture.height ?? 0)" + (picture.author?.name.map { ", par \($0)" } ?? "") + "\nClique pour l'utiliser")
        .accessibilityLabel("Utiliser cette image")
    }
}
