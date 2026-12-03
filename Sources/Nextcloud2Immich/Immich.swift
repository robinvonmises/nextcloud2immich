import Foundation

/// Immich over its REST API, authenticated with an API key.
struct ImmichClient {
    let base: String   // e.g. http://192.168.178.10:2283 (without /api)
    let key: String

    init(url: String, key: String) {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty, !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/api") { s.removeLast(4) }
        base = s
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var webURL: URL? { URL(string: base) }

    private func request(_ path: String, method: String = "GET", body: Any? = nil) throws -> URLRequest {
        guard let url = URL(string: base + "/api" + path) else { throw AppError("Immich: ungültige Adresse") }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    private func call(_ path: String, method: String = "GET", body: Any? = nil, what: String) async throws -> Any {
        let (data, response) = try await URLSession.shared.data(for: try request(path, method: method, body: body))
        try checkStatus(response as! HTTPURLResponse, data, what)
        if data.isEmpty { return [:] as [String: Any] }
        return try JSONSerialization.jsonObject(with: data)
    }

    // MARK: Server

    struct Version { let major: Int; let minor: Int; let patch: Int
        var text: String { "\(major).\(minor).\(patch)" }
    }

    func version() async throws -> Version {
        let json = try await call("/server/version", what: "Immich") as? [String: Any] ?? [:]
        return Version(major: json["major"] as? Int ?? 0, minor: json["minor"] as? Int ?? 0, patch: json["patch"] as? Int ?? 0)
    }

    /// Name of the key's owner; also proves the key works.
    func me() async throws -> String {
        let json = try await call("/users/me", what: "Immich") as? [String: Any] ?? [:]
        return (json["name"] as? String) ?? (json["email"] as? String) ?? "?"
    }

    // MARK: Albums

    /// Album name → id of the user's own albums. Older Immich versions
    /// don't know the `isOwned` filter, so ownership is checked here.
    func albums() async throws -> [String: String] {
        let list = try await call("/albums", what: "Immich-Alben") as? [[String: Any]] ?? []
        let me = try? await call("/users/me", what: "Immich") as? [String: Any]
        let myId = me?["id"] as? String
        var result: [String: String] = [:]
        for album in list {
            if let myId, let owner = album["ownerId"] as? String, owner != myId { continue }
            if let name = album["albumName"] as? String, let id = album["id"] as? String, result[name] == nil {
                result[name] = id
            }
        }
        return result
    }

    func createAlbum(_ name: String) async throws -> String {
        let json = try await call("/albums", method: "POST", body: ["albumName": name], what: "Album anlegen") as? [String: Any]
        guard let id = json?["id"] as? String else { throw AppError("Album anlegen: unerwartete Antwort") }
        return id
    }

    func addAssets(_ ids: [String], toAlbum album: String) async throws {
        _ = try await call("/albums/\(album)/assets", method: "PUT", body: ["ids": ids], what: "Album füllen")
    }

    // MARK: Assets

    enum Check { case upload, duplicate(String), unsupported }

    /// Asks Immich whether it already has a file with this SHA-1.
    func check(id: String, sha1: String) async throws -> Check {
        let json = try await call("/assets/bulk-upload-check", method: "POST",
                                  body: ["assets": [["id": id, "checksum": sha1]]],
                                  what: "Duplikatprüfung") as? [String: Any]
        guard let result = (json?["results"] as? [[String: Any]])?.first else { return .upload }
        if result["action"] as? String == "reject" {
            if let asset = result["assetId"] as? String { return .duplicate(asset) }
            if result["reason"] as? String == "unsupported-format" { return .unsupported }
        }
        return .upload
    }

    struct Uploaded { let id: String; let duplicate: Bool }

    /// Uploads one file as multipart form. The body is written to a temporary
    /// file first so large videos never sit in memory.
    func upload(file: URL, filename: String, created: Date, modified: Date, sha1: String,
                sidecar: URL?, legacyFields: Bool,
                progress: @escaping (Int64) -> Void) async throws -> Uploaded {
        let boundary = "n2i-" + UUID().uuidString
        let body = AppPaths.temp.appendingPathComponent("body-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: body) }

        var fields: [(String, String)] = [
            ("fileCreatedAt", Format.iso.string(from: created)),
            ("fileModifiedAt", Format.iso.string(from: modified)),
            ("filename", filename),
        ]
        if legacyFields {
            // Immich 1.x/2.x still require these; 3.x dropped them.
            fields += [("deviceAssetId", "n2i-\(sha1)"), ("deviceId", "Nextcloud2Immich")]
        }
        try Multipart.write(to: body, boundary: boundary, fields: fields,
                            files: [("assetData", file, filename)] + (sidecar.map { [("sidecarData", $0, filename + ".xmp")] } ?? []))

        var r = try request("/assets", method: "POST")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 600
        let (data, response) = try await Transfer.shared.upload(r, fromFile: body, progress: progress)
        try checkStatus(response, data, "Upload")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String else {
            throw AppError("Upload: unerwartete Antwort")
        }
        return Uploaded(id: id, duplicate: (json["status"] as? String) == "duplicate")
    }
}

enum Multipart {
    static func write(to url: URL, boundary: String, fields: [(String, String)],
                      files: [(field: String, url: URL, filename: String)]) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        func put(_ s: String) throws { try out.write(contentsOf: Data(s.utf8)) }

        for (name, value) in fields {
            try put("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        for file in files {
            let safeName = file.filename.replacingOccurrences(of: "\"", with: "'")
            try put("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(safeName)\"\r\n")
            try put("Content-Type: \(Media.mimeType(for: file.filename))\r\n\r\n")
            let input = try FileHandle(forReadingFrom: file.url)
            defer { try? input.close() }
            while let chunk = try input.read(upToCount: 4 << 20), !chunk.isEmpty {
                try Task.checkCancellation()
                try out.write(contentsOf: chunk)
            }
            try put("\r\n")
        }
        try put("--\(boundary)--\r\n")
    }
}
