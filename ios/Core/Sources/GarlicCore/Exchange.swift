import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public typealias ProgressHandler = @Sendable (_ count: Int64, _ size: Int64) -> Void

/// One HTTP request on its own connection. SaveMgr closes every connection after
/// replying, so sessions are never shared. File bodies stream to and from disk.
final class Exchange: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Reply {
        let status: Int
        let contentType: String
        /// Body of a JSON or error reply. Empty when the body went to the target file.
        let data: Data
        let received: Int64
        let expected: Int64
    }

    private static let bodyLimit = 16 * 1024 * 1024
    private let target: URL?
    private let uploadSize: Int64?
    private let progress: ProgressHandler
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    // Only used on the session's serial delegate queue.
    private var continuation: CheckedContinuation<Reply, Error>?
    private var response: HTTPURLResponse?
    private var output: FileHandle?
    private var data = Data()
    private var received: Int64 = 0
    private var failure: Error?
    private var reportedAt = Date.distantPast

    private init(target: URL?, uploadSize: Int64?, progress: @escaping ProgressHandler) {
        self.target = target
        self.uploadSize = uploadSize
        self.progress = progress
    }

    static func run(_ request: URLRequest, upload: Document?, target: URL? = nil,
                    progress: @escaping ProgressHandler) async throws -> Reply {
        let exchange = Exchange(target: target, uploadSize: upload?.size, progress: progress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { exchange.start(request, upload: upload, $0) }
        } onCancel: { exchange.cancel() }
    }

    private func start(_ request: URLRequest, upload: Document?, _ continuation: CheckedContinuation<Reply, Error>) {
        self.continuation = continuation
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = request.timeoutInterval
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.connectionProxyDictionary = [:]
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        let task = upload.map { session.uploadTask(with: request, fromFile: $0.url) } ?? session.dataTask(with: request)
        lock.lock()
        self.task = task
        let stop = cancelled
        lock.unlock()
        task.resume()
        if stop { task.cancel() }
        session.finishTasksAndInvalidate()
    }

    private func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func report(_ count: Int64, _ size: Int64) {
        let now = Date()
        guard count == size || now.timeIntervalSince(reportedAt) > 0.1 else { return }
        reportedAt = now
        progress(count, size)
    }

    static func isFile(_ type: String) -> Bool {
        let type = type.lowercased()
        return !isBlank(type) && !type.hasPrefix("application/json") && !type.hasPrefix("text/")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if let uploadSize { report(totalBytesSent, uploadSize) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let reply = response as? HTTPURLResponse
        self.response = reply
        if let target, let reply, reply.statusCode == 200,
           Self.isFile(reply.value(forHTTPHeaderField: "Content-Type") ?? "") {
            do {
                try Data().write(to: target)
                output = try FileHandle(forWritingTo: target)
            } catch {
                failure = error
                completionHandler(.cancel)
                return
            }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        received += Int64(data.count)
        do {
            if let output {
                try output.write(contentsOf: data)
                report(received, response?.expectedContentLength ?? -1)
            } else {
                try require(self.data.count + data.count <= Self.bodyLimit, "Response too large.")
                self.data.append(data)
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do { try output?.close() } catch { failure = failure ?? error }
        let continuation = self.continuation
        self.continuation = nil
        if let failure {
            continuation?.resume(throwing: failure)
        } else if let error {
            continuation?.resume(throwing: Self.translate(error))
        } else if let response {
            continuation?.resume(returning: Reply(
                status: response.statusCode,
                contentType: response.value(forHTTPHeaderField: "Content-Type") ?? "",
                data: data, received: received, expected: response.expectedContentLength))
        } else {
            continuation?.resume(throwing: SaveError("Unexpected response from SaveMgr."))
        }
    }

    private static func translate(_ error: Error) -> Error {
        switch (error as? URLError)?.code {
        case .cancelled?: return CancellationError()
        case .timedOut?, .cannotConnectToHost?, .cannotFindHost?, .notConnectedToInternet?:
            return SaveError("SaveMgr did not respond. Check the console and try again.", unreachable: true)
        case .networkConnectionLost?:
            return SaveError("The connection to the PS5 was interrupted. Keep the app open during transfers.")
        default: return SaveError(error.localizedDescription)
        }
    }
}
