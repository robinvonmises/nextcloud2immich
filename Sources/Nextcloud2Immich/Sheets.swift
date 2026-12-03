import SwiftUI
import AppKit

// MARK: - Nextcloud folder browser

struct NextcloudBrowser: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var importer: Importer
    @Environment(\.dismiss) private var dismiss

    @AppStorage("lastNextcloudPath") private var path = "/"
    @State private var folders: [DavEntry] = []
    @State private var mediaHere = 0
    @State private var loading = false
    @State private var error: String?
    @State private var userId: String?
    @State private var selected: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "cloud.fill").foregroundStyle(Theme.nextcloud)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Nextcloud-Ordner wählen").font(.system(size: 15, weight: .semibold))
                    Text("Ordner anklicken zum Öffnen, Häkchen setzen für mehrere").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            .padding(16)
            breadcrumb.padding(.horizontal, 16).padding(.bottom, 10)
            Divider()
            Group {
                if let error {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 30)).foregroundStyle(Theme.bad)
                        Text(error).font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Button("Erneut versuchen") { load() }
                    }
                    .padding(30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(folders, id: \.path) { folder in
                        HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { selected.contains(folder.path) },
                            set: { on in
                                if on { if !selected.contains(folder.path) { selected.append(folder.path) } }
                                else { selected.removeAll { $0 == folder.path } }
                            }))
                            .toggleStyle(.checkbox).labelsHidden()
                            .help("Für die Übertragung auswählen")
                        Button { open(folder.path) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill").foregroundStyle(Theme.nextcloud)
                                Text(folder.name).font(.system(size: 13))
                                Spacer()
                                if folder.size > 0 {
                                    Text(Format.bytes(folder.size)).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        }
                        .padding(.vertical, 3)
                    }
                    .overlay {
                        if folders.isEmpty && !loading {
                            Text("Keine Unterordner").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Divider()
            HStack {
                if selected.isEmpty {
                    if !folders.isEmpty {
                        Button("Alle auswählen") { selected = folders.map(\.path) }.buttonStyle(.link)
                    }
                    Text(mediaHere > 0 ? "\(Format.count(mediaHere)) Fotos/Videos direkt in diesem Ordner" : "")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Button("Auswahl aufheben") { selected = [] }.buttonStyle(.link)
                }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(selected.isEmpty ? "Diesen Ordner übertragen"
                       : (selected.count == 1 ? "1 Ordner übertragen" : "\(selected.count) Ordner übertragen")) {
                    importer.choose(.nextcloud(paths: selected.isEmpty ? [path] : selected))
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(error != nil || loading)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 520)
        .onAppear { load() }
    }

    private var breadcrumb: some View {
        let parts = path.split(separator: "/").map(String.init)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button { open("/") } label: { Image(systemName: "house.fill") }.buttonStyle(.plain)
                    .foregroundStyle(parts.isEmpty ? Theme.nextcloud : .secondary)
                ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                    Button(part) { open("/" + parts.prefix(i + 1).joined(separator: "/")) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: i == parts.count - 1 ? .semibold : .regular))
                        .foregroundStyle(i == parts.count - 1 ? Theme.nextcloud : .secondary)
                }
            }
        }
    }

    private func open(_ p: String) {
        path = p
        selected = []
        load()
    }

    private func load() {
        let nc = config.nextcloud
        let target = path
        loading = true
        error = nil
        Task {
            do {
                let id: String
                if let userId { id = userId } else { id = try await nc.account().id; userId = id }
                let entries = try await nc.list(userId: id, path: target)
                guard target == path else { return }
                folders = entries.filter { $0.isFolder && !Media.isJunk($0.name) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                mediaHere = entries.filter { !$0.isFolder && Media.kind(of: $0.name) != nil }.count
            } catch {
                if target != "/" && (error as? AppError)?.errorDescription?.contains("404") == true {
                    path = "/"
                    loading = false
                    load()
                    return
                }
                self.error = error.localizedDescription
                folders = []
            }
            loading = false
        }
    }
}

// MARK: - Settings

struct SettingsSheet: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var updater: Updater
    @Environment(\.dismiss) private var dismiss

    @State private var ncStatus: (Bool, String)?
    @State private var immichStatus: (Bool, String)?
    @State private var testingNC = false
    @State private var testingImmich = false
    @State private var historyCount = History.count

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "gearshape.fill").foregroundStyle(Theme.immich)
                Text("Einstellungen").font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .padding(16)
            Form {
                Section {
                    TextField("Server", text: $config.ncServer, prompt: Text("https://intersphere.me"))
                    TextField("Benutzer", text: $config.ncUser)
                    SecureField("App-Passwort", text: $config.ncPassword)
                    HStack {
                        Button("Verbindung testen") { testNextcloud() }.disabled(!config.nextcloudReady || testingNC)
                        if testingNC { ProgressView().controlSize(.small) }
                        status(ncStatus)
                    }
                } header: {
                    Label("Nextcloud", systemImage: "cloud.fill").foregroundStyle(Theme.nextcloud)
                } footer: {
                    Text("App-Passwort anlegen: Nextcloud → Persönliche Einstellungen → Sicherheit → „Neues App-Passwort erstellen“.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }

                Section {
                    TextField("Adresse", text: $config.immichURL, prompt: Text("http://192.168.178.x:2283"))
                    SecureField("API-Schlüssel", text: $config.immichKey)
                    HStack {
                        Button("Verbindung testen") { testImmich() }.disabled(!config.immichReady || testingImmich)
                        if testingImmich { ProgressView().controlSize(.small) }
                        status(immichStatus)
                    }
                } header: {
                    Label("Immich", systemImage: "photo.stack.fill").foregroundStyle(Theme.immich)
                } footer: {
                    Text("API-Schlüssel anlegen: Immich → Kontoeinstellungen → API-Schlüssel. Nötige Rechte: asset.upload, album.create, album.read, albumAsset.create (oder einfach „Alle“).")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }

                Section {
                    Stepper("Gleichzeitige Dateien: \(config.parallel)", value: $config.parallel, in: 1...6)
                    Toggle("Schon übertragene Dateien überspringen", isOn: $config.skipKnown)
                    HStack {
                        Text("Gemerkt: \(Format.count(historyCount)) Dateien").foregroundStyle(.secondary)
                        Spacer()
                        Button("Vergessen") { History.clear(); historyCount = 0 }.disabled(historyCount == 0)
                    }
                } header: {
                    Label("Übertragung", systemImage: "arrow.up.arrow.down")
                } footer: {
                    Text("Doppelte Fotos erkennt Immich ohnehin selbst. Das Überspringen spart nur das erneute Herunterladen aus Nextcloud. Originale bleiben immer unverändert.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Updates automatisch installieren", isOn: $updater.autoInstall)
                    HStack {
                        Text("Version \(updater.currentVersion) (Build \(updater.currentBuild))").foregroundStyle(.secondary)
                        Spacer()
                        if !updater.message.isEmpty { Text(updater.message).font(.system(size: 11)).foregroundStyle(.secondary) }
                        if updater.available != nil {
                            Button("Jetzt installieren") { updater.install() }.disabled(updater.installing)
                        } else {
                            Button("Prüfen") { Task { await updater.check(userInitiated: true) } }
                        }
                    }
                } header: {
                    Label("Updates", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            Divider()
            HStack {
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButtonStyle())
            }
            .padding(16)
        }
        .frame(width: 560, height: 700)
    }

    @ViewBuilder
    private func status(_ s: (Bool, String)?) -> some View {
        if let s {
            Label(s.1, systemImage: s.0 ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .font(.system(size: 12))
                .foregroundStyle(s.0 ? Theme.ok : Theme.bad)
                .lineLimit(2)
        }
    }

    private func testNextcloud() {
        testingNC = true
        ncStatus = nil
        let nc = config.nextcloud
        Task {
            do {
                let account = try await nc.account()
                _ = try await nc.list(userId: account.id, path: "/")
                ncStatus = (true, "Verbunden als \(account.displayName)")
            } catch {
                ncStatus = (false, error.localizedDescription)
            }
            testingNC = false
        }
    }

    private func testImmich() {
        testingImmich = true
        immichStatus = nil
        let immich = config.immich
        Task {
            do {
                let version = try await immich.version()
                let name = (try? await immich.me()) ?? ""
                _ = try await immich.albums()
                immichStatus = (true, "Immich \(version.text)" + (name.isEmpty ? "" : " · \(name)"))
            } catch {
                immichStatus = (false, error.localizedDescription)
            }
            testingImmich = false
        }
    }
}
