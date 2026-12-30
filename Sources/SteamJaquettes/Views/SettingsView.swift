import SwiftUI

/// Demande la clé SteamGridDB, à la place des images proposées.
struct KeyCard: View {
    @Environment(Library.self) private var library
    @State private var key = ""

    /// Biblijeu, sur le même Mac, utilise la même clé.
    private static let biblijeuKey: String? = {
        let key = UserDefaults(suiteName: "com.biblijeu.app")?.string(forKey: "steamGridDBKey")?.trimmingCharacters(in: .whitespaces)
        return key?.isEmpty == false ? key : nil
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pour proposer des images, il faut une clé SteamGridDB").font(.headline)
            Text("Elle est gratuite :\n1. Connecte-toi sur steamgriddb.com avec ton compte Steam.\n2. Ouvre les préférences, onglet API, et crée une clé.\n3. Colle-la ici.")
            HStack {
                SecureField("Clé SteamGridDB", text: $key).textFieldStyle(.roundedBorder).frame(maxWidth: 320).onSubmit { library.setKey(key) }
                Button("Enregistrer") { library.setKey(key) }.buttonStyle(.borderedProminent)
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                Link("Obtenir une clé", destination: SteamGridDB.keyPage)
            }
            if let shared = Self.biblijeuKey {
                Button("Reprendre la clé déjà enregistrée dans Biblijeu") { library.setKey(shared) }
            }
            Text("Sans clé, tu peux quand même utiliser tes propres images : glisse-les sur l'aperçu, ou passe par « Autres choix ».")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }
}

struct SettingsView: View {
    @Environment(Library.self) private var library
    @AppStorage(SelfUpdate.automaticKey) private var automatic = true
    @State private var key = ""

    var body: some View {
        Form {
            Section("SteamGridDB") {
                SecureField("Clé", text: $key).onSubmit { library.setKey(key) }
                HStack {
                    Link("Obtenir une clé", destination: SteamGridDB.keyPage)
                    Spacer()
                    Button("Enregistrer") { library.setKey(key) }.disabled(key == library.config.apiKey)
                }
            }
            Section("Mises à jour") {
                Toggle(SelfUpdate.automaticTitle, isOn: $automatic)
                LabeledContent("Version \(SelfUpdate.currentVersion)") { Button("Rechercher") { SelfUpdate.checkNow() } }
            }
            if let account = library.account {
                Section("Fichiers") {
                    LabeledContent("Images et liste des jeux") {
                        Button("Montrer dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([account.shortcuts]) }
                    }
                    Text("Avant la première modification, l'appli garde une copie de ta liste de jeux : shortcuts.vdf.jaquettes-sauvegarde.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { key = library.config.apiKey }
    }
}
