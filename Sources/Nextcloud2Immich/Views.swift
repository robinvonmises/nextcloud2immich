import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Look

enum Theme {
    static let nextcloud = Color(red: 0.0, green: 0.51, blue: 0.79)
    static let immich = Color(red: 0.26, green: 0.31, blue: 0.69)
    static let accent = LinearGradient(colors: [nextcloud, immich], startPoint: .leading, endPoint: .trailing)
    static let ok = Color(red: 0.2, green: 0.7, blue: 0.45)
    static let warn = Color.orange
    static let bad = Color(red: 0.88, green: 0.3, blue: 0.3)
}

struct Card<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.vertical, 11)
            .background(Theme.accent.opacity(enabled ? 1 : 0.4), in: Capsule())
            .shadow(color: Theme.immich.opacity(enabled ? 0.35 : 0), radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Pill: View {
    let text: String
    let color: Color
    var icon: String?
    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
    }
}

struct StatTile: View {
    let value: String
    let label: String
    let icon: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Window

struct ContentView: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var importer: Importer
    @EnvironmentObject var ui: UIState

    var body: some View {
        ZStack {
            Background()
            VStack(spacing: 0) {
                Header()
                    .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 14)
                if let error = importer.errorMessage {
                    ErrorBanner(text: error) { importer.errorMessage = nil }
                        .padding(.horizontal, 28).padding(.bottom, 10)
                }
                Group {
                    switch importer.stage {
                    case .idle: SourceView()
                    case .scanning: ScanningView()
                    case .review: ReviewView()
                    case .running: RunningView()
                    case .finished: DoneView()
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: importer.stage)
        }
        .frame(minWidth: 780, minHeight: 600)
        .sheet(isPresented: $ui.showSettings) { SettingsSheet() }
        .sheet(isPresented: $ui.showBrowser) { NextcloudBrowser() }
    }
}

struct Background: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(colors: [Theme.nextcloud.opacity(scheme == .dark ? 0.28 : 0.16), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 650)
            RadialGradient(colors: [Theme.immich.opacity(scheme == .dark ? 0.32 : 0.16), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 700)
        }
        .ignoresSafeArea()
    }
}

struct Header: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var importer: Importer
    @EnvironmentObject var ui: UIState
    @EnvironmentObject var updater: Updater

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.accent)
                Image(systemName: "photo.stack.fill").font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)
            .shadow(color: Theme.immich.opacity(0.3), radius: 6, y: 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Nextcloud").foregroundStyle(Theme.nextcloud)
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                    Text("Immich").foregroundStyle(Theme.immich)
                }
                .font(.system(size: 20, weight: .bold, design: .rounded))
                Text("Ordner werden zu Alben").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if updater.available != nil && !updater.autoInstall {
                Button("Update installieren") { updater.install() }.buttonStyle(.link)
            }
            Pill(text: "Nextcloud", color: config.nextcloudReady ? Theme.ok : .secondary,
                 icon: config.nextcloudReady ? "checkmark" : "minus")
            Pill(text: "Immich", color: config.immichReady ? Theme.ok : Theme.warn,
                 icon: config.immichReady ? "checkmark" : "exclamationmark")
            Button { ui.showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 15))
                    .frame(width: 32, height: 32)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Einstellungen")
            .disabled(importer.stage == .running)
        }
    }
}

struct ErrorBanner: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad)
            Text(text).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Theme.bad.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - 1. Choose a folder

struct SourceView: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var importer: Importer
    @EnvironmentObject var ui: UIState
    @State private var targeted = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 18) {
                    dropZone
                    nextcloudCard
                }
                .frame(height: 250)
                AlbumOptions()
            }
            .padding(.horizontal, 28).padding(.bottom, 28).padding(.top, 4)
        }
    }

    private var dropZone: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.immich.opacity(targeted ? 0.25 : 0.12)).frame(width: 74, height: 74)
                Image(systemName: targeted ? "folder.fill.badge.plus" : "folder.badge.plus")
                    .font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.immich)
            }
            .scaleEffect(targeted ? 1.08 : 1)
            Text("Ordner hierher ziehen").font(.system(size: 17, weight: .semibold))
            Text("Einer oder mehrere vom Mac, samt Unterordnern").font(.system(size: 12)).foregroundStyle(.secondary)
            Button("Ordner auswählen …") { pickLocal() }.buttonStyle(.link)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(targeted ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.secondary.opacity(0.35)))
        )
        .animation(.easeOut(duration: 0.15), value: targeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            guard !providers.isEmpty else { return false }
            let group = DispatchGroup()
            let found = DroppedFolders()
            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    defer { group.leave() }
                    var isDir: ObjCBool = false
                    guard let url, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                          isDir.boolValue else { return }
                    found.add(url)
                }
            }
            group.notify(queue: .main) {
                let folders = found.all.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                if folders.isEmpty {
                    importer.errorMessage = "Bitte Ordner hineinziehen, keine einzelnen Dateien."
                } else {
                    importer.choose(.local(folders))
                }
            }
            return true
        }
    }

    private var nextcloudCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.nextcloud.opacity(0.12)).frame(width: 74, height: 74)
                Image(systemName: "cloud.fill").font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.nextcloud)
            }
            Text("Aus Nextcloud").font(.system(size: 17, weight: .semibold))
            Text("Ordner direkt vom Server, per WebDAV").font(.system(size: 12)).foregroundStyle(.secondary)
            if config.nextcloudReady {
                Button("Nextcloud-Ordner wählen …") { ui.showBrowser = true }.buttonStyle(.link)
            } else {
                Button("Nextcloud einrichten …") { ui.showSettings = true }.buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private func pickLocal() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Auswählen"
        panel.message = "Einen oder mehrere Ordner wählen (⌘-Klick für mehrere)"
        if panel.runModal() == .OK, !panel.urls.isEmpty { importer.choose(.local(panel.urls)) }
    }
}

struct AlbumOptions: View {
    @EnvironmentObject var config: Config
    var exampleRoot = "Urlaub"

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Label("Albumnamen", systemImage: "rectangle.stack").font(.system(size: 14, weight: .semibold))
                Picker("", selection: $config.albumMode) {
                    ForEach(AlbumMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 420)
                HStack(spacing: 18) {
                    Toggle("Obersten Ordner mit in den Namen", isOn: $config.includeRoot)
                        .disabled(config.albumMode != .fullPath)
                    HStack(spacing: 6) {
                        Text("Trennzeichen")
                        TextField("", text: $config.separator).frame(width: 50).textFieldStyle(.roundedBorder)
                    }
                    .disabled(config.albumMode != .fullPath)
                    Toggle("Videos mitnehmen", isOn: $config.includeVideos)
                }
                .font(.system(size: 12))
                VStack(alignment: .leading, spacing: 6) {
                    example(["Italien"], "IMG_0001.jpg")
                    example(["Italien", "Rom"], "IMG_0002.jpg")
                    example([], "IMG_0003.jpg")
                }
                .padding(12)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func example(_ folders: [String], _ file: String) -> some View {
        HStack(spacing: 8) {
            Text(([exampleRoot] + folders + [file]).joined(separator: "/"))
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
            Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
            Text("Album „\(config.albumName(root: exampleRoot, folders: folders))“")
                .font(.system(size: 12, weight: .semibold))
        }
    }
}

// MARK: - 2. Scanning

struct ScanningView: View {
    @EnvironmentObject var importer: Importer
    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            ProgressView().controlSize(.large)
            Text("Ordner werden durchsucht …").font(.system(size: 17, weight: .semibold))
            Text("\(Format.count(importer.scanFolders)) Ordner · \(Format.count(importer.scanFiles)) Fotos und Videos")
                .font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
            if let s = importer.source { Text(s.label).font(.system(size: 11)).foregroundStyle(.tertiary) }
            Button("Abbrechen") { importer.cancelScan() }.padding(.top, 6)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 3. Review

struct ReviewView: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var importer: Importer
    @State private var showOptions = false

    private var selected: [AlbumPlan] { importer.albums.filter(\.enabled) }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                StatTile(value: Format.count(selected.count), label: "Alben", icon: "rectangle.stack.fill", color: Theme.immich)
                StatTile(value: Format.count(selected.reduce(0) { $0 + $1.photos }), label: "Fotos", icon: "photo.fill", color: Theme.nextcloud)
                StatTile(value: Format.count(selected.reduce(0) { $0 + $1.videos }), label: "Videos", icon: "video.fill", color: .pink)
                StatTile(value: Format.bytes(selected.reduce(0) { $0 + $1.size }), label: "Gesamt", icon: "externaldrive.fill", color: .teal)
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(importer.source?.label ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                            Text(importer.ignoredFiles > 0
                                 ? "\(Format.count(importer.ignoredFiles)) andere Dateien werden ignoriert · Namen lassen sich anklicken und ändern"
                                 : "Namen lassen sich anklicken und ändern")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(showOptions ? "Fertig" : "Benennung …") { withAnimation { showOptions.toggle() } }
                            .buttonStyle(.link)
                        Menu("Auswahl") {
                            Button("Alle auswählen") { importer.setAllEnabled(true) }
                            Button("Keine auswählen") { importer.setAllEnabled(false) }
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    if showOptions {
                        AlbumOptions(exampleRoot: importer.source?.rootName ?? "Urlaub")
                            .padding(.horizontal, 12).padding(.bottom, 12)
                    }
                    Divider()
                    if importer.albums.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 34)).foregroundStyle(.tertiary)
                            Text("Keine Fotos oder Videos gefunden").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(importer.albums) { album in
                                    AlbumRow(album: album)
                                    Divider().padding(.leading, 52)
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                Button { importer.reset() } label: { Label("Anderer Ordner", systemImage: "chevron.left") }
                Spacer()
                Text(config.skipKnown ? "Schon übertragene Dateien werden übersprungen" : "")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Button { importer.start() } label: {
                    Label("Übertragen", systemImage: "arrow.up.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(selected.isEmpty || !config.immichReady)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 24)
        .onChange(of: config.albumMode) { _ in importer.rebuildPlan() }
        .onChange(of: config.includeRoot) { _ in importer.rebuildPlan() }
        .onChange(of: config.separator) { _ in importer.rebuildPlan() }
        .onChange(of: config.includeVideos) { _ in importer.rebuildPlan() }
    }
}

struct AlbumRow: View {
    @EnvironmentObject var importer: Importer
    let album: AlbumPlan
    @State private var name = ""

    var body: some View {
        HStack(spacing: 14) {
            Toggle("", isOn: Binding(get: { album.enabled }, set: { importer.setEnabled(album.key, $0) }))
                .toggleStyle(.checkbox).labelsHidden()
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.immich.opacity(0.12))
                Image(systemName: "rectangle.stack.fill").font(.system(size: 13)).foregroundStyle(Theme.immich)
            }
            .frame(width: 30, height: 30)
            TextField("Albumname", text: $name, onCommit: { importer.rename(album.key, to: name) })
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            if album.exists { Pill(text: "wird ergänzt", color: Theme.nextcloud, icon: "plus") }
            else { Pill(text: "neu", color: Theme.ok, icon: "sparkles") }
            Text(counts).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 170, alignment: .trailing)
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .opacity(album.enabled ? 1 : 0.45)
        .onAppear { name = album.name }
        .onChange(of: album.name) { name = $0 }
    }

    private var counts: String {
        var parts: [String] = []
        if album.photos > 0 { parts.append("\(Format.count(album.photos)) Fotos") }
        if album.videos > 0 { parts.append("\(Format.count(album.videos)) Videos") }
        parts.append(Format.bytes(album.size))
        return parts.joined(separator: " · ")
    }
}

// MARK: - 4. Running

struct ProgressRing: View {
    let fraction: Double
    var lineWidth: CGFloat = 14
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.002, fraction))
                .stroke(AngularGradient(colors: [Theme.nextcloud, Theme.immich, Theme.nextcloud], center: .center),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: fraction)
        }
    }
}

struct RunningView: View {
    @EnvironmentObject var importer: Importer

    var body: some View {
        let s = importer.stats
        VStack(spacing: 16) {
            Card {
                HStack(spacing: 28) {
                    ZStack {
                        ProgressRing(fraction: s.fraction)
                        VStack(spacing: 2) {
                            Text("\(Int(s.fraction * 100)) %").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                            Text(importer.paused ? "pausiert" : Format.speed(s.speed))
                                .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .frame(width: 150, height: 150)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(Format.count(s.filesDone)) von \(Format.count(s.filesTotal)) Dateien")
                            .font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                        Text(importer.paused ? "Pausiert – laufende Dateien werden noch fertig übertragen"
                             : "Noch etwa \(Format.duration(s.eta))")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Pill(text: "\(Format.count(s.uploaded)) neu", color: Theme.ok, icon: "arrow.up")
                            Pill(text: "\(Format.count(s.duplicates + s.known)) schon da", color: Theme.nextcloud, icon: "checkmark")
                            if s.skipped > 0 { Pill(text: "\(s.skipped) übersprungen", color: .secondary, icon: "forward") }
                            if s.failed > 0 { Pill(text: "\(s.failed) Fehler", color: Theme.bad, icon: "xmark") }
                        }
                        HStack(spacing: 10) {
                            Button { importer.togglePause() } label: {
                                Label(importer.paused ? "Fortsetzen" : "Pause", systemImage: importer.paused ? "play.fill" : "pause.fill")
                            }
                            Button(role: .destructive) { importer.cancel() } label: { Label("Abbrechen", systemImage: "stop.fill") }
                                .disabled(importer.cancelled)
                        }
                        .padding(.top, 4)
                    }
                    Spacer()
                }
            }
            HStack(alignment: .top, spacing: 16) {
                Card(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Gerade dabei").font(.system(size: 13, weight: .semibold))
                        if importer.active.isEmpty {
                            Text(importer.cancelled ? "Wird abgebrochen …" : "Bereitet vor …")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        ForEach(importer.active.values.sorted { $0.id < $1.id }) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Image(systemName: icon(item.phase)).foregroundStyle(color(item.phase)).frame(width: 16)
                                    Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(item.phase.rawValue).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                ProgressView(value: item.fraction).tint(color(item.phase)).controlSize(.small)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                Card(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Alben").font(.system(size: 13, weight: .semibold))
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(importer.albums.filter(\.enabled)) { album in
                                    HStack(spacing: 8) {
                                        Image(systemName: album.done + album.failed >= album.items.count ? "checkmark.circle.fill" : "circle.dotted")
                                            .foregroundStyle(album.done + album.failed >= album.items.count ? Theme.ok : .secondary)
                                        Text(album.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Text("\(album.done)/\(album.items.count)").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 24)
    }

    private func icon(_ p: ActiveItem.Phase) -> String {
        switch p {
        case .download: return "icloud.and.arrow.down"
        case .check: return "magnifyingglass"
        case .upload: return "arrow.up.circle"
        case .waiting: return "clock"
        }
    }

    private func color(_ p: ActiveItem.Phase) -> Color {
        switch p {
        case .download: return Theme.nextcloud
        case .check: return .secondary
        case .upload: return Theme.immich
        case .waiting: return Theme.warn
        }
    }
}

// MARK: - 5. Done

struct DoneView: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var importer: Importer

    var body: some View {
        let s = importer.stats
        VStack(spacing: 16) {
            Card {
                HStack(spacing: 20) {
                    ZStack {
                        Circle().fill((importer.cancelled ? Theme.warn : (s.failed > 0 ? Theme.warn : Theme.ok)).opacity(0.15))
                        Image(systemName: importer.cancelled ? "stop.circle.fill" : (s.failed > 0 ? "exclamationmark.circle.fill" : "checkmark.circle.fill"))
                            .font(.system(size: 40))
                            .foregroundStyle(importer.cancelled ? Theme.warn : (s.failed > 0 ? Theme.warn : Theme.ok))
                    }
                    .frame(width: 80, height: 80)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(importer.cancelled ? "Abgebrochen" : (s.failed > 0 ? "Fertig, mit Fehlern" : "Fertig!"))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("\(Format.count(s.filesDone)) Dateien in \(Format.duration((s.finished ?? Date()).timeIntervalSince(s.started)))")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            HStack(spacing: 12) {
                StatTile(value: Format.count(s.uploaded), label: "neu hochgeladen", icon: "arrow.up.circle.fill", color: Theme.ok)
                StatTile(value: Format.count(s.duplicates + s.known), label: "waren schon in Immich", icon: "checkmark.circle.fill", color: Theme.nextcloud)
                StatTile(value: Format.count(s.albumsCreated), label: "Alben neu angelegt", icon: "rectangle.stack.fill.badge.plus", color: Theme.immich)
                StatTile(value: Format.count(s.failed + s.skipped), label: "Fehler / übersprungen", icon: "xmark.circle.fill", color: s.failed + s.skipped > 0 ? Theme.bad : .secondary)
            }
            if !importer.failures.isEmpty {
                Card(padding: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Probleme").font(.system(size: 13, weight: .semibold))
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(importer.failures) { f in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "xmark.circle").foregroundStyle(Theme.bad)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("\(f.name)  ·  \(f.album)").font(.system(size: 12, weight: .medium))
                                            Text(f.reason).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                Spacer()
            }
            HStack {
                Button { importer.reset() } label: { Label("Neuer Ordner", systemImage: "folder.badge.plus") }
                Button { importer.stage = .review } label: { Label("Zur Übersicht", systemImage: "list.bullet") }
                Spacer()
                if importer.failures.contains(where: { $0.item != nil }) {
                    Button { importer.retryFailed() } label: { Label("Fehlgeschlagene erneut", systemImage: "arrow.clockwise") }
                }
                if let url = config.immich.webURL {
                    Button { NSWorkspace.shared.open(url) } label: { Label("Immich öffnen", systemImage: "safari") }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 24)
    }
}

/// Collects dropped folders from several item providers.
final class DroppedFolders: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func add(_ url: URL) { lock.lock(); urls.append(url); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}
