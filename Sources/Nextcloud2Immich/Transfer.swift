import Foundation

/// Downloads and uploads with byte-level progress.
///
/// The async URLSession APIs don't report download progress reliably, so
/// this wraps classic tasks with one shared delegate.
final class Transfer: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = Transfer()

    private final class Handler {
        let progress: (Int64) -> Void
        var destination: URL?
        var moveError: Error?
        var data = Data()
        let finish: (Result<(Data, HTTPURLResponse), Error>) -> Void
        init(progress: @escaping (Int64) -> Void, destination: URL?,
             finish: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
            self.progress = progress
            self.destination = destination
            self.finish = finish
        }
    }

    private let lock = NSLock()
    // Keyed by the task object itself: task identifiers are only unique per session.
    private var handlers: [ObjectIdentifier: (task: URLSessionTask, handler: Handler)] = [:]
    // Created once, up front. A lazy var raced when the first files started in
    // parallel: two sessions, clashing task ids, and transfers that never finished.
    private var session: URLSession!

    private override init() {
        super.init()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 180
        cfg.timeoutIntervalForResource = 24 * 3600
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: queue)
    }

    /// Stops every running transfer (used by "Abbrechen").
    func cancelAll() {
        lock.lock()
        let tasks = handlers.values.map(\.task)
        lock.unlock()
        tasks.forEach { $0.cancel() }
    }

    /// Downloads `request` into `destination`. `progress` receives byte deltas.
    func download(_ request: URLRequest, to destination: URL,
                  progress: @escaping (Int64) -> Void) async throws -> HTTPURLResponse {
        let task = session.downloadTask(with: request)
        let (_, response) = try await run(task, destination: destination, progress: progress)
        return response
    }

    /// Uploads the body stored in `file`. `progress` receives byte deltas.
    func upload(_ request: URLRequest, fromFile file: URL,
                progress: @escaping (Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        let task = session.uploadTask(with: request, fromFile: file)
        return try await run(task, destination: nil, progress: progress)
    }

    private func run(_ task: URLSessionTask, destination: URL?,
                     progress: @escaping (Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
                let handler = Handler(progress: progress, destination: destination) { cont.resume(with: $0) }
                lock.lock(); handlers[ObjectIdentifier(task)] = (task, handler); lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func handler(_ task: URLSessionTask) -> Handler? {
        lock.lock(); defer { lock.unlock() }
        return handlers[ObjectIdentifier(task)]?.handler
    }

    // MARK: Delegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        handler(downloadTask)?.progress(bytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let h = handler(downloadTask), let dest = h.destination else { return }
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(code) {
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: location, to: dest)
            } catch {
                h.moveError = error
            }
        } else {
            h.data = (try? Data(contentsOf: location)) ?? Data()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        handler(task)?.progress(bytesSent)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(dataTask)?.data.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let h = handlers.removeValue(forKey: ObjectIdentifier(task))?.handler
        lock.unlock()
        guard let h else { return }
        if let error {
            h.finish(.failure(error))
        } else if let moveError = h.moveError {
            h.finish(.failure(moveError))
        } else if let response = task.response as? HTTPURLResponse {
            h.finish(.success((h.data, response)))
        } else {
            h.finish(.failure(URLError(.badServerResponse)))
        }
    }
}
