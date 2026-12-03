import Foundation
import AppKit

/// Where the photos come from: one or more folders. Each chosen folder is
/// treated on its own, exactly as if it had been chosen alone.
enum Source: Equatable {
    case nextcloud(paths: [String])
    case local([URL])

    static func name(ofNextcloud path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty || name == "/" ? "Nextcloud" : name
    }

    var rootNames: [String] {
        switch self {
        case .nextcloud(let paths): return paths.map(Source.name(ofNextcloud:))
        case .local(let urls): return urls.map(\.lastPathComponent)
        }
    }

    /// Name of the first chosen folder (for examples).
    var rootName: String { rootNames.first ?? "Import" }

    var label: String {
        switch self {
        case .nextcloud(let paths):
            if paths.count == 1 { return "Nextcloud: " + (paths[0].isEmpty ? "/" : paths[0]) }
            let parent = ((paths[0] as NSString).deletingLastPathComponent as String)
            return "Nextcloud: \(paths.count) Ordner in " + (parent.isEmpty ? "/" : parent)
        case .local(let urls):
            let home = NSHomeDirectory()
            if urls.count == 1 { return urls[0].path.replacingOccurrences(of: home, with: "~") }
            return "\(urls.count) Ordner in " + urls[0].deletingLastPathComponent().path.replacingOccurrences(of: home, with: "~")
        }
    }
}

/// One photo or video found below the chosen folder.
struct MediaItem: Identifiable, Hashable {
    let id: String            // remote path or local path
    let name: String
    let root: String          // name of the chosen folder this file belongs to
    let folders: [String]     // folders between the chosen root and the file
    let size: Int64
    let modified: Date
    let isVideo: Bool
    let remotePath: String?
    let localURL: URL?
    var sidecar: String?      // remote path or local path of an .xmp next to it
    let version: String       // ETag or size+date, for "already transferred"
}

struct AlbumPlan: Identifiable, Hashable {
    var id: String { key }
    let key: String           // generated name
    var name: String          // possibly renamed by the user
    var items: [MediaItem]
    var enabled = true
    var exists = false
    var done = 0
    var failed = 0

    var size: Int64 { items.reduce(0) { $0 + $1.size } }
    var photos: Int { items.filter { !$0.isVideo }.count }
    var videos: Int { items.filter { $0.isVideo }.count }
}

struct Stats {
    var filesTotal = 0
    var bytesTotal: Int64 = 0       // weighted: downloads count too
    var bytesDone: Int64 = 0
    var uploaded = 0
    var duplicates = 0
    var known = 0
    var skipped = 0
    var failed = 0
    var albumsCreated = 0
    var speed: Double = 0
    var started = Date()
    var finished: Date?

    var filesDone: Int { uploaded + duplicates + known + skipped + failed }
    var fraction: Double { bytesTotal > 0 ? min(1, Double(bytesDone) / Double(bytesTotal)) : 0 }
    var eta: Double { speed > 0 ? Double(bytesTotal - bytesDone) / speed : .infinity }
}

struct ActiveItem: Identifiable {
    enum Phase: String { case download = "Lädt aus Nextcloud", check = "Prüft", upload = "Lädt zu Immich", waiting = "Wartet" }
    let id: String
    let name: String
    let album: String
    var phase: Phase
    var done: Int64
    let total: Int64
    var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
}

struct Failure: Identifiable {
    let id = UUID()
    let name: String
    let album: String
    let reason: String
    let item: MediaItem?
}

@MainActor
final class Importer: ObservableObject {
    static let shared = Importer()

    enum Stage { case idle, scanning, review, running, finished }

    @Published var stage: Stage = .idle
    @Published var source: Source?
    @Published var scanFolders = 0
    @Published var scanFiles = 0
    @Published var albums: [AlbumPlan] = []
    @Published var ignoredFiles = 0
    @Published var stats = Stats()
    @Published var active: [String: ActiveItem] = [:]
    @Published var failures: [Failure] = []
    @Published var paused = false
    @Published var cancelled = false
    @Published var errorMessage: String?

    var isBusy: Bool { stage == .scanning || stage == .running }

    private var items: [MediaItem] = []
    private var renamed: [String: String] = [:]
    private var disabled: Set<String> = []
    private var existingAlbums: [String: String] = [:]
    private var scanTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private let gate = PauseGate()
    private var counted: [String: Int64] = [:]
    private var speedSamples: [(Date, Int64)] = []
    private var movedBytes: Int64 = 0
    private var speedTimer: Timer?
    private var activity: NSObjectProtocol?
    private var userId = ""

    private var config: Config { Config.shared }

    // MARK: Scan

    func choose(_ source: Source) {
        guard !isBusy else { return }
        self.source = source
        renamed = [:]
        disabled = []
        scan()
    }

    func scan() {
        guard let source else { return }
        stage = .scanning
        errorMessage = nil
        scanFolders = 0
        scanFiles = 0
        ignoredFiles = 0
        items = []
        let nc = config.nextcloud
        let immich = config.immich
        let immichReady = config.immichReady
        scanTask = Task {
            do {
                let found: [MediaItem]
                switch source {
                case .nextcloud(let paths):
                    let account = try await nc.account()
                    userId = account.id
                    var all: [MediaItem] = []
                    for path in paths { all += try await scanNextcloud(nc, userId: account.id, root: path) }
                    found = all
                case .local(let urls):
                    var all: [MediaItem] = []
                    for url in urls { all += try await scanLocal(url) }
                    found = all
                }
                try Task.checkCancellation()
                existingAlbums = immichReady ? ((try? await immich.albums()) ?? [:]) : [:]
                items = found
                rebuildPlan()
                stage = .review
            } catch is CancellationError {
                stage = .idle
            } catch {
                errorMessage = error.localizedDescription
                stage = .idle
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        stage = .idle
    }

    private func scanNextcloud(_ nc: NextcloudClient, userId: String, root: String) async throws -> [MediaItem] {
        var result: [MediaItem] = []
        var queue = [root]
        let rootDepth = root.split(separator: "/").count
        let rootName = Source.name(ofNextcloud: root)
        while !queue.isEmpty {
            try Task.checkCancellation()
            // A few folders at a time keeps large trees quick without hammering the server.
            let batch = Array(queue.prefix(4))
            queue.removeFirst(batch.count)
            let listings = try await withThrowingTaskGroup(of: [DavEntry].self, returning: [[DavEntry]].self) { group in
                for folder in batch { group.addTask { try await nc.list(userId: userId, path: folder) } }
                var all: [[DavEntry]] = []
                for try await l in group { all.append(l) }
                return all
            }
            for entries in listings {
                scanFolders += 1
                let sidecars = Set(entries.filter { !$0.isFolder && Media.isSidecar($0.name) }.map(\.path))
                for e in entries where !Media.isJunk(e.name) {
                    if e.isFolder {
                        queue.append(e.path)
                        continue
                    }
                    guard let kind = Media.kind(of: e.name) else {
                        if !Media.isSidecar(e.name) { ignoredFiles += 1 }
                        continue
                    }
                    let parts = e.path.split(separator: "/").map(String.init)
                    let folders = Array(parts.dropFirst(rootDepth).dropLast())
                    var item = MediaItem(id: "nc:" + e.path, name: e.name, root: rootName, folders: folders, size: e.size,
                                         modified: e.modified ?? Date(), isVideo: kind == .video,
                                         remotePath: e.path, localURL: nil, sidecar: nil,
                                         version: e.etag.isEmpty ? "\(e.size)" : e.etag)
                    item.sidecar = [e.path + ".xmp", (e.path as NSString).deletingPathExtension + ".xmp"]
                        .first { sidecars.contains($0) }
                    result.append(item)
                    scanFiles += 1
                }
            }
        }
        return result
    }

    private func scanLocal(_ root: URL) async throws -> [MediaItem] {
        let rootDepth = root.standardizedFileURL.pathComponents.count
        let rootName = root.lastPathComponent
        let task = Task.detached(priority: .userInitiated) { () throws -> ([MediaItem], Int, Int) in
            var result: [MediaItem] = []
            var ignored = 0, folders = 0
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
                throw AppError("Ordner kann nicht gelesen werden")
            }
            while let url = e.nextObject() as? URL {
                try Task.checkCancellation()
                let v = try? url.resourceValues(forKeys: Set(keys))
                if v?.isDirectory == true { folders += 1; continue }
                let name = url.lastPathComponent
                if Media.isJunk(name) { continue }
                guard let kind = Media.kind(of: name) else {
                    if !Media.isSidecar(name) { ignored += 1 }
                    continue
                }
                let comps = url.standardizedFileURL.pathComponents
                let size = Int64(v?.fileSize ?? 0)
                let modified = v?.contentModificationDate ?? Date()
                var item = MediaItem(id: "local:" + url.path, name: name, root: rootName,
                                     folders: Array(comps.dropFirst(rootDepth).dropLast()),
                                     size: size, modified: modified, isVideo: kind == .video,
                                     remotePath: nil, localURL: url, sidecar: nil,
                                     version: "\(size)-\(Int(modified.timeIntervalSince1970))")
                let fm = FileManager.default
                item.sidecar = [url.path + ".xmp", url.deletingPathExtension().path + ".xmp"]
                    .first { fm.fileExists(atPath: $0) }
                result.append(item)
            }
            return (result, ignored, folders)
        }
        let (found, ignored, folders) = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        ignoredFiles += ignored
        scanFolders += folders + 1
        scanFiles += found.count
        return found
    }

    // MARK: Plan

    /// Groups the found files into albums according to the current settings.
    func rebuildPlan() {
        guard source != nil else { return }
        var groups: [String: [MediaItem]] = [:]
        for item in items where config.includeVideos || !item.isVideo {
            groups[config.albumName(root: item.root, folders: item.folders), default: []].append(item)
        }
        albums = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { key in
            let name = renamed[key] ?? key
            return AlbumPlan(key: key, name: name,
                             items: groups[key]!.sorted { $0.id < $1.id },
                             enabled: !disabled.contains(key),
                             exists: existingAlbums[name] != nil)
        }
    }

    func setEnabled(_ key: String, _ on: Bool) {
        if on { disabled.remove(key) } else { disabled.insert(key) }
        if let i = albums.firstIndex(where: { $0.key == key }) { albums[i].enabled = on }
    }

    func setAllEnabled(_ on: Bool) {
        for i in albums.indices { setEnabled(albums[i].key, on) }
    }

    func rename(_ key: String, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        renamed[key] = clean.isEmpty ? nil : clean
        if let i = albums.firstIndex(where: { $0.key == key }) {
            albums[i].name = clean.isEmpty ? key : clean
            albums[i].exists = existingAlbums[albums[i].name] != nil
        }
    }

    func reset() {
        guard !isBusy else { return }
        stage = .idle
        source = nil
        albums = []
        items = []
        failures = []
        errorMessage = nil
    }

    // MARK: Run

    func start(retrying: [MediaItem]? = nil) {
        guard config.immichReady else { errorMessage = "Bitte zuerst Immich in den Einstellungen einrichten."; return }
        if case .nextcloud = source, !config.nextcloudReady {
            errorMessage = "Bitte zuerst Nextcloud in den Einstellungen einrichten."; return
        }

        // (album name, item) pairs, album by album
        var work: [(String, MediaItem)] = []
        if let retrying {
            let byId = Dictionary(albums.flatMap { a in a.items.map { ($0.id, a.name) } }, uniquingKeysWith: { a, _ in a })
            work = retrying.map { (byId[$0.id] ?? $0.root, $0) }
            for i in albums.indices { albums[i].failed = 0 }
        } else {
            for i in albums.indices { albums[i].done = 0; albums[i].failed = 0 }
            work = albums.filter(\.enabled).flatMap { a in a.items.map { (a.name, $0) } }
        }
        guard !work.isEmpty else { return }

        let remote = { (item: MediaItem) in item.remotePath != nil }
        stats = Stats()
        stats.filesTotal = work.count
        stats.bytesTotal = work.reduce(0) { $0 + $1.1.size * (remote($1.1) ? 2 : 1) }
        failures = []
        counted = [:]
        active = [:]
        speedSamples = []
        movedBytes = 0
        paused = false
        cancelled = false
        errorMessage = nil
        stage = .running
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                          reason: "Fotos werden zu Immich übertragen")
        speedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in Importer.shared.tick() }
        }

        let ctx = RunContext(nc: config.nextcloud, userId: userId, immich: config.immich,
                             skipKnown: config.skipKnown, sourceKey: sourceKey)
        let parallel = max(1, min(8, config.parallel))
        let gate = self.gate
        runTask = Task {
            await gate.set(false)
            do {
                let version = try await ctx.immich.version()
                ctx.legacy = version.major < 3
                ctx.albums = AlbumSync(immich: ctx.immich, known: try await ctx.immich.albums())
            } catch {
                errorMessage = error.localizedDescription
                finish()
                return
            }
            await withTaskGroup(of: Void.self) { group in
                var iterator = work.makeIterator()
                for _ in 0..<parallel {
                    if case let (album, item)? = iterator.next() {
                        group.addTask { await Importer.process(item, album: album, ctx: ctx, gate: gate) }
                    }
                }
                while await group.next() != nil {
                    if Task.isCancelled { break }
                    if case let (album, item)? = iterator.next() {
                        group.addTask { await Importer.process(item, album: album, ctx: ctx, gate: gate) }
                    }
                }
            }
            for (name, error) in await ctx.albums.flushAll() {
                failures.append(Failure(name: "Album „\(name)“", album: name, reason: error, item: nil))
            }
            stats.albumsCreated = await ctx.albums.created
            await ctx.history.save()
            finish()
        }
    }

    private var sourceKey: String {
        switch source {
        case .nextcloud: return "nc:\(config.ncUser)@\(config.ncServer)"
        default: return "local"
        }
    }

    func togglePause() {
        paused.toggle()
        let p = paused
        Task { await gate.set(p) }
    }

    func cancel() {
        cancelled = true
        runTask?.cancel()
        Transfer.shared.cancelAll()
        Task {
            await gate.set(false)
            // Safety net: never leave the window stuck in "Wird abgebrochen …".
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if stage == .running && cancelled { finish() }
        }
    }

    func retryFailed() {
        let list = failures.compactMap(\.item)
        guard !list.isEmpty else { return }
        start(retrying: list)
    }

    private func finish() {
        speedTimer?.invalidate()
        speedTimer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        active = [:]
        stats.finished = Date()
        stats.speed = 0
        stage = .finished
        NSApp.dockTile.badgeLabel = nil
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        AppPaths.cleanTemp()
        Task {
            existingAlbums = (try? await config.immich.albums()) ?? existingAlbums
            for i in albums.indices { albums[i].exists = existingAlbums[albums[i].name] != nil }
        }
    }

    private func tick() {
        let now = Date()
        speedSamples.append((now, movedBytes))
        speedSamples.removeAll { now.timeIntervalSince($0.0) > 8 }
        if let first = speedSamples.first, let last = speedSamples.last, last.0 > first.0 {
            stats.speed = paused ? 0 : Double(last.1 - first.1) / last.0.timeIntervalSince(first.0)
        }
        NSApp.dockTile.badgeLabel = "\(Int(stats.fraction * 100))%"
    }

    // MARK: Progress reports (from worker tasks)

    func setActive(_ item: MediaItem, album: String, phase: ActiveItem.Phase) {
        let total = item.size * (item.remotePath != nil ? 2 : 1)
        if var a = active[item.id] {
            a.phase = phase
            active[item.id] = a
        } else {
            active[item.id] = ActiveItem(id: item.id, name: item.name, album: album, phase: phase,
                                         done: counted[item.id] ?? 0, total: total)
        }
    }

    func add(_ bytes: Int64, for item: MediaItem) {
        let weight = item.size * (item.remotePath != nil ? 2 : 1)
        let before = counted[item.id] ?? 0
        let after = min(weight, before + bytes)
        counted[item.id] = after
        stats.bytesDone += after - before
        movedBytes += bytes
        active[item.id]?.done = after
    }

    /// Forgets the bytes of a failed attempt before retrying.
    func rewind(_ item: MediaItem) {
        stats.bytesDone -= counted[item.id] ?? 0
        counted[item.id] = 0
        active[item.id]?.done = 0
    }

    enum Outcome { case uploaded, duplicate, known, unsupported, failed(String) }

    func done(_ item: MediaItem, album: String, _ outcome: Outcome) {
        let weight = item.size * (item.remotePath != nil ? 2 : 1)
        stats.bytesDone += weight - (counted[item.id] ?? 0)
        counted[item.id] = weight
        active[item.id] = nil
        let index = albums.firstIndex { $0.name == album }
        switch outcome {
        case .uploaded: stats.uploaded += 1
        case .duplicate: stats.duplicates += 1
        case .known: stats.known += 1
        case .unsupported:
            stats.skipped += 1
            failures.append(Failure(name: item.name, album: album, reason: "Format wird von Immich nicht unterstützt", item: nil))
        case .failed(let reason):
            stats.failed += 1
            failures.append(Failure(name: item.name, album: album, reason: reason, item: item))
            if let index { albums[index].failed += 1 }
            return
        }
        if let index { albums[index].done += 1 }
    }

    // MARK: Worker

    nonisolated private static func process(_ item: MediaItem, album: String, ctx: RunContext, gate: PauseGate) async {
        await gate.wait()
        if Task.isCancelled { return }
        let key = ctx.sourceKey + "|" + item.id + "|" + item.version

        if ctx.skipKnown, let asset = await ctx.history.asset(for: key) {
            await ctx.albums.add(asset, to: album)
            await Importer.shared.done(item, album: album, .known)
            return
        }

        var attempt = 0
        while true {
            do {
                let outcome = try await transfer(item, album: album, key: key, ctx: ctx)
                await Importer.shared.done(item, album: album, outcome)
                return
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    await MainActor.run { Importer.shared.active[item.id] = nil }
                    return
                }
                attempt += 1
                guard attempt < 4, isRetryable(error) else {
                    await Importer.shared.done(item, album: album, .failed(error.localizedDescription))
                    return
                }
                await Importer.shared.rewind(item)
                await Importer.shared.setActive(item, album: album, phase: .waiting)
                try? await Task.sleep(nanoseconds: UInt64(attempt * attempt) * 5_000_000_000)
            }
        }
    }

    nonisolated private static func transfer(_ item: MediaItem, album: String, key: String,
                                             ctx: RunContext) async throws -> Outcome {
        let me = await Importer.shared
        var temps: [URL] = []
        defer { temps.forEach { try? FileManager.default.removeItem(at: $0) } }

        // 1. Get the file onto this Mac.
        let file: URL
        var sidecar: URL?
        if let remote = item.remotePath {
            await me.setActive(item, album: album, phase: .download)
            let dest = AppPaths.temp.appendingPathComponent(UUID().uuidString + "-" + item.name)
            temps.append(dest)
            try await ctx.nc.download(userId: ctx.userId, path: remote, to: dest) { delta in
                Task { @MainActor in me.add(delta, for: item) }
            }
            file = dest
            if let xmp = item.sidecar {
                let dest = AppPaths.temp.appendingPathComponent(UUID().uuidString + ".xmp")
                temps.append(dest)
                try? await ctx.nc.download(userId: ctx.userId, path: xmp, to: dest) { _ in }
                if FileManager.default.fileExists(atPath: dest.path) { sidecar = dest }
            }
        } else if let local = item.localURL {
            file = local
            sidecar = item.sidecar.map { URL(fileURLWithPath: $0) }
        } else {
            throw AppError("Keine Quelle")
        }

        // 2. Does Immich already have it?
        await me.setActive(item, album: album, phase: .check)
        let sha = try await Task.detached(priority: .utility) { try Hash.sha1(file) }.value
        switch try await ctx.immich.check(id: item.id, sha1: sha) {
        case .duplicate(let asset):
            await ctx.albums.add(asset, to: album)
            await ctx.history.set(key, asset)
            return .duplicate
        case .unsupported:
            return .unsupported
        case .upload:
            break
        }

        // 3. Upload.
        await me.setActive(item, album: album, phase: .upload)
        let size = item.size
        var sent: Int64 = 0
        let result = try await ctx.immich.upload(
            file: file, filename: item.name, created: item.modified, modified: item.modified,
            sha1: sha, sidecar: sidecar, legacyFields: ctx.legacy
        ) { delta in
            // The multipart body is slightly bigger than the file; cap at the file size.
            let counted = max(0, min(delta, size - sent))
            sent += counted
            if counted > 0 { Task { @MainActor in me.add(counted, for: item) } }
        }
        await ctx.albums.add(result.id, to: album)
        await ctx.history.set(key, result.id)
        return result.duplicate ? .duplicate : .uploaded
    }
}

/// Everything the worker tasks share during one run.
final class RunContext: @unchecked Sendable {
    let nc: NextcloudClient
    let userId: String
    let immich: ImmichClient
    let skipKnown: Bool
    let sourceKey: String
    var legacy = false
    var albums: AlbumSync
    let history = History()

    init(nc: NextcloudClient, userId: String, immich: ImmichClient, skipKnown: Bool, sourceKey: String) {
        self.nc = nc
        self.userId = userId
        self.immich = immich
        self.skipKnown = skipKnown
        self.sourceKey = sourceKey
        self.albums = AlbumSync(immich: immich, known: [:])
    }
}

/// Creates albums on first use and adds assets in batches.
actor AlbumSync {
    private let immich: ImmichClient
    private var ids: [String: String]
    private var creating: [String: Task<String, Error>] = [:]
    private var pending: [String: [String]] = [:]
    private var errors: [String: String] = [:]
    private(set) var created = 0

    init(immich: ImmichClient, known: [String: String]) {
        self.immich = immich
        self.ids = known
    }

    func add(_ asset: String, to album: String) async {
        pending[album, default: []].append(asset)
        if pending[album]!.count >= 25 { await flush(album) }
    }

    private func albumId(_ name: String) async throws -> String {
        if let id = ids[name] { return id }
        if let task = creating[name] { return try await task.value }
        let immich = self.immich
        let task = Task { try await immich.createAlbum(name) }
        creating[name] = task
        do {
            let id = try await task.value
            ids[name] = id
            created += 1
            creating[name] = nil
            return id
        } catch {
            creating[name] = nil
            throw error
        }
    }

    private func flush(_ album: String) async {
        let list = pending[album] ?? []
        pending[album] = []
        guard !list.isEmpty else { return }
        do {
            let id = try await albumId(album)
            try await immich.addAssets(Array(Set(list)), toAlbum: id)
        } catch {
            errors[album] = error.localizedDescription
        }
    }

    /// Adds everything still pending; returns album errors.
    func flushAll() async -> [(String, String)] {
        for album in pending.keys { await flush(album) }
        return errors.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}

/// Remembers which files already went to Immich, so a second run over the
/// same folder doesn't download everything again.
actor History {
    private var map: [String: String]
    private var dirty = 0
    private static var file: URL { AppPaths.support.appendingPathComponent("history.json") }

    init() {
        if let data = try? Data(contentsOf: History.file),
           let m = try? JSONDecoder().decode([String: String].self, from: data) {
            map = m
        } else {
            map = [:]
        }
    }

    func asset(for key: String) -> String? { map[key] }

    func set(_ key: String, _ asset: String) {
        map[key] = asset
        dirty += 1
        if dirty >= 50 { save() }
    }

    func save() {
        dirty = 0
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: History.file, options: .atomic)
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: file)
    }

    static var count: Int {
        guard let data = try? Data(contentsOf: file),
              let m = try? JSONDecoder().decode([String: String].self, from: data) else { return 0 }
        return m.count
    }
}

actor PauseGate {
    private var paused = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func set(_ value: Bool) {
        paused = value
        if !value {
            waiters.forEach { $0.resume() }
            waiters = []
        }
    }

    func wait() async {
        guard paused else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}
