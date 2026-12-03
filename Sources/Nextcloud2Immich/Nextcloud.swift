import Foundation

/// A file or folder on the Nextcloud server.
struct DavEntry: Hashable {
    let path: String          // decoded, relative to the user's files root, starts with "/"
    let name: String
    let isFolder: Bool
    let size: Int64
    let modified: Date?
    let etag: String
}

/// Nextcloud over WebDAV only: login check, folder listing, downloads.
struct NextcloudClient {
    let server: URL?
    let user: String
    let password: String

    init(server: String, user: String, password: String) {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty, !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        self.server = URL(string: s)
        self.user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var auth: String {
        "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    private func request(_ url: URL, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        r.httpMethod = method
        r.setValue(auth, forHTTPHeaderField: "Authorization")
        r.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        return r
    }

    struct Account { let id: String; let displayName: String }

    /// The user id (may differ from the login name, e.g. when logging in with an e-mail address).
    func account() async throws -> Account {
        guard let server, let url = URL(string: server.absoluteString + "/ocs/v2.php/cloud/user?format=json") else {
            throw AppError("Nextcloud: ungültige Serveradresse")
        }
        let (data, response) = try await URLSession.shared.data(for: request(url))
        try checkStatus(response as! HTTPURLResponse, data, "Nextcloud")
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ocs = json["ocs"] as? [String: Any],
              let d = ocs["data"] as? [String: Any],
              let id = d["id"] as? String else {
            throw AppError("Nextcloud: unerwartete Antwort")
        }
        return Account(id: id, displayName: (d["display-name"] as? String) ?? (d["displayname"] as? String) ?? id)
    }

    /// e.g. https://host/remote.php/dav/files/<id>
    func davRoot(_ userId: String) -> String {
        (server?.absoluteString ?? "") + "/remote.php/dav/files/" + encodeSegment(userId)
    }

    func url(userId: String, path: String) -> URL? {
        let segments = path.split(separator: "/").map { encodeSegment(String($0)) }
        return URL(string: davRoot(userId) + "/" + segments.joined(separator: "/"))
    }

    /// Lists one folder (Depth 1). The folder itself is not included.
    func list(userId: String, path: String) async throws -> [DavEntry] {
        guard let url = url(userId: userId, path: path) else { throw AppError("Ungültiger Pfad: \(path)") }
        var r = request(url, method: "PROPFIND")
        r.setValue("1", forHTTPHeaderField: "Depth")
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("""
        <?xml version="1.0"?>
        <d:propfind xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
          <d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:getetag/><oc:size/></d:prop>
        </d:propfind>
        """.utf8)
        let (data, response) = try await URLSession.shared.data(for: r)
        try checkStatus(response as! HTTPURLResponse, data, "Nextcloud")

        let rootPath = URL(string: davRoot(userId))?.path ?? ""
        let parser = PropfindParser(data: data)
        let own = "/" + path.split(separator: "/").joined(separator: "/")
        return parser.parse().compactMap { raw -> DavEntry? in
            let decoded = raw.href.removingPercentEncoding ?? raw.href
            guard decoded.hasPrefix(rootPath) else { return nil }
            var rel = String(decoded.dropFirst(rootPath.count))
            while rel.count > 1, rel.hasSuffix("/") { rel.removeLast() }
            if rel.isEmpty { rel = "/" }
            if rel == own || (own == "/" && rel == "/") { return nil }
            let name = (rel as NSString).lastPathComponent
            return DavEntry(path: rel, name: name, isFolder: raw.isFolder, size: raw.size,
                            modified: raw.modified.flatMap { Format.httpDate.date(from: $0) },
                            etag: raw.etag)
        }
    }

    func download(userId: String, path: String, to destination: URL,
                  progress: @escaping (Int64) -> Void) async throws {
        guard let url = url(userId: userId, path: path) else { throw AppError("Ungültiger Pfad: \(path)") }
        var r = request(url)
        r.timeoutInterval = 180
        let response = try await Transfer.shared.download(r, to: destination, progress: progress)
        try checkStatus(response, Data(), "Nextcloud-Download")
    }
}

/// Minimal parser for PROPFIND multistatus answers.
private final class PropfindParser: NSObject, XMLParserDelegate {
    struct Raw { var href = ""; var isFolder = false; var size: Int64 = 0; var modified: String?; var etag = "" }

    private let parser: XMLParser
    private var results: [Raw] = []
    private var current: Raw?
    private var text = ""

    init(data: Data) {
        parser = XMLParser(data: data)
        super.init()
        parser.shouldProcessNamespaces = true
        parser.delegate = self
    }

    func parse() -> [Raw] {
        parser.parse()
        return results
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        switch name {
        case "response": current = Raw()
        case "collection": current?.isFolder = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href": current?.href = value
        case "getcontentlength": if let n = Int64(value) { current?.size = n }
        case "size": if let n = Int64(value), current?.size == 0 { current?.size = n }
        case "getlastmodified": if !value.isEmpty { current?.modified = value }
        case "getetag": current?.etag = value.replacingOccurrences(of: "\"", with: "")
        case "response": if let c = current { results.append(c) }; current = nil
        default: break
        }
        text = ""
    }
}
