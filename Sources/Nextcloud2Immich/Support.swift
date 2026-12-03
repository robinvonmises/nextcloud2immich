import Foundation
import CryptoKit
import UniformTypeIdentifiers

// MARK: - Storage

enum AppPaths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Nextcloud2Immich", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Scratch space for downloads and upload bodies; emptied on every start.
    static var temp: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Nextcloud2Immich", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cleanTemp() {
        try? FileManager.default.removeItem(at: temp)
    }
}

/// Secrets (Nextcloud app password, Immich API key).
///
/// Like Nextcloud Folder Sync, they live in files only this user can read
/// (mode 600): with a self-signed certificate the keychain would ask for the
/// login password after every update. Both secrets can be revoked at any
/// time on the server.
enum SecretStore {
    private static func file(_ name: String) -> URL {
        AppPaths.support.appendingPathComponent(name)
    }

    static func load(_ name: String) -> String {
        guard let data = try? Data(contentsOf: file(name)),
              let decoded = Data(base64Encoded: data),
              let value = String(data: decoded, encoding: .utf8) else { return "" }
        return value
    }

    static func save(_ name: String, _ value: String) {
        let url = file(name)
        try? FileManager.default.removeItem(at: url)
        guard !value.isEmpty else { return }
        FileManager.default.createFile(atPath: url.path,
                                       contents: Data(value.utf8).base64EncodedData(),
                                       attributes: [.posixPermissions: 0o600])
    }
}

// MARK: - Settings

enum AlbumMode: String, CaseIterable, Identifiable {
    case fullPath, lastFolder, single
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fullPath: return "Ganzer Pfad"
        case .lastFolder: return "Nur Ordnername"
        case .single: return "Ein Album"
        }
    }
}

@MainActor
final class Config: ObservableObject {
    static let shared = Config()
    private let d = UserDefaults.standard

    @Published var ncServer: String { didSet { d.set(ncServer, forKey: "ncServer") } }
    @Published var ncUser: String { didSet { d.set(ncUser, forKey: "ncUser") } }
    @Published var ncPassword: String { didSet { SecretStore.save("nextcloud", ncPassword) } }
    @Published var immichURL: String { didSet { d.set(immichURL, forKey: "immichURL") } }
    @Published var immichKey: String { didSet { SecretStore.save("immich", immichKey) } }

    @Published var albumMode: AlbumMode { didSet { d.set(albumMode.rawValue, forKey: "albumMode") } }
    @Published var includeRoot: Bool { didSet { d.set(includeRoot, forKey: "includeRoot") } }
    @Published var separator: String { didSet { d.set(separator, forKey: "separator") } }
    @Published var parallel: Int { didSet { d.set(parallel, forKey: "parallel") } }
    @Published var skipKnown: Bool { didSet { d.set(skipKnown, forKey: "skipKnown") } }
    @Published var includeVideos: Bool { didSet { d.set(includeVideos, forKey: "includeVideos") } }

    init() {
        ncServer = d.string(forKey: "ncServer") ?? "https://intersphere.me"
        ncUser = d.string(forKey: "ncUser") ?? ""
        ncPassword = SecretStore.load("nextcloud")
        immichURL = d.string(forKey: "immichURL") ?? ""
        immichKey = SecretStore.load("immich")
        albumMode = AlbumMode(rawValue: d.string(forKey: "albumMode") ?? "") ?? .fullPath
        includeRoot = d.object(forKey: "includeRoot") as? Bool ?? true
        separator = d.string(forKey: "separator") ?? " - "
        parallel = d.object(forKey: "parallel") as? Int ?? 3
        skipKnown = d.object(forKey: "skipKnown") as? Bool ?? true
        includeVideos = d.object(forKey: "includeVideos") as? Bool ?? true
    }

    var nextcloudReady: Bool { !ncServer.isEmpty && !ncUser.isEmpty && !ncPassword.isEmpty }
    var immichReady: Bool { !immichURL.isEmpty && !immichKey.isEmpty }

    var nextcloud: NextcloudClient {
        NextcloudClient(server: ncServer, user: ncUser, password: ncPassword)
    }

    var immich: ImmichClient {
        ImmichClient(url: immichURL, key: immichKey)
    }

    /// Album name for a file in `folders` (path below the chosen folder).
    func albumName(root: String, folders: [String]) -> String {
        let sep = separator.isEmpty ? " - " : separator
        switch albumMode {
        case .single:
            return root
        case .lastFolder:
            return folders.last ?? root
        case .fullPath:
            if folders.isEmpty { return root }
            return ((includeRoot ? [root] : []) + folders).joined(separator: sep)
        }
    }
}

// MARK: - Media types

enum Media {
    static let photo: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "heic", "heif", "hif", "gif", "webp", "avif", "tif", "tiff", "bmp",
        "jxl", "jp2", "psd", "svg", "insp",
        // RAW
        "dng", "arw", "cr2", "cr3", "crw", "nef", "nrw", "orf", "raf", "rw2", "rwl", "srw", "pef", "x3f",
        "3fr", "ari", "dcr", "erf", "iiq", "k25", "kdc", "mef", "mos", "mrw", "ori", "raw", "sr2", "srf",
    ]
    static let video: Set<String> = [
        "mp4", "m4v", "mov", "qt", "3gp", "3gpp", "avi", "mkv", "mts", "m2ts", "mpg", "mpeg", "mp2t",
        "webm", "wmv", "flv", "insv", "vob", "ts",
    ]

    enum Kind { case photo, video }

    static func kind(of name: String) -> Kind? {
        let ext = (name as NSString).pathExtension.lowercased()
        if photo.contains(ext) { return .photo }
        if video.contains(ext) { return .video }
        return nil
    }

    static func isSidecar(_ name: String) -> Bool {
        (name as NSString).pathExtension.lowercased() == "xmp"
    }

    static func isJunk(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("._") || name == "Thumbs.db" || name.hasPrefix("~$")
    }

    static func mimeType(for name: String) -> String {
        let ext = (name as NSString).pathExtension
        return UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
    }
}

// MARK: - Helpers

enum Hash {
    /// SHA-1 of a file as hex, read in chunks (Immich identifies files by SHA-1).
    static func sha1(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.SHA1()
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func speed(_ perSecond: Double) -> String {
        guard perSecond > 0 else { return "–" }
        return ByteCountFormatter.string(fromByteCount: Int64(perSecond), countStyle: .file) + "/s"
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "–" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .abbreviated
        f.allowedUnits = seconds >= 3600 ? [.hour, .minute] : (seconds >= 60 ? [.minute] : [.second])
        f.calendar?.locale = Locale(identifier: "de_DE")
        return f.string(from: seconds) ?? "–"
    }

    static func count(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "de_DE")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let httpDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()
}

struct AppError: LocalizedError {
    let errorDescription: String?
    /// Network trouble or a busy server: worth another try.
    var retryable = false
    init(_ text: String, retryable: Bool = false) {
        errorDescription = text
        self.retryable = retryable
    }
}

func isRetryable(_ error: Error) -> Bool {
    if let e = error as? AppError { return e.retryable }
    if let e = error as? URLError {
        switch e.code {
        case .cancelled, .userAuthenticationRequired, .badURL, .unsupportedURL: return false
        default: return true
        }
    }
    return false
}

/// Encodes one path segment for a URL (spaces, umlauts, #, ? …).
func encodeSegment(_ s: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

func checkStatus(_ response: HTTPURLResponse, _ data: Data, _ what: String) throws {
    let code = response.statusCode
    guard !(200..<300).contains(code) else { return }
    var detail = String(decoding: data.prefix(300), as: UTF8.self)
    if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let message = json["message"] {
        detail = "\(message)"
    }
    switch code {
    case 401: throw AppError("\(what): Anmeldung abgelehnt (401). Zugangsdaten prüfen.")
    case 403: throw AppError("\(what): keine Berechtigung (403). \(detail)")
    case 404: throw AppError("\(what): nicht gefunden (404).")
    case 408, 429, 500...599: throw AppError("\(what): Server meldet \(code). \(detail)", retryable: true)
    default: throw AppError("\(what): Fehler \(code). \(detail)")
    }
}
