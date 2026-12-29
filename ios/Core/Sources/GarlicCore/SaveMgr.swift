import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public func waitForProfiles(
    read: () async throws -> JSON,
    waiting: () async -> Void,
    pause: () async throws -> Void = { try await Task.sleep(nanoseconds: 2_000_000_000) },
    limit: TimeInterval = 45
) async throws -> JSON {
    let deadline = Date().addingTimeInterval(limit)
    for attempt in 1... {
        do {
            return try await read()
        } catch let error as SaveError where error.unreachable {
            if attempt == 23 || Date() >= deadline { throw error }
            await waiting()
            try await pause()
        }
    }
    throw CancellationError()
}

/// Client for the SaveMgr HTTP API. Run one operation at a time: the console
/// mounts a single save.
public final class SaveMgr: @unchecked Sendable {
    private let origin: String
    private let progress: ProgressHandler

    public convenience init(host: String, progress: @escaping ProgressHandler = { _, _ in }) throws {
        try require(privateAddress(host), "Use a private IPv4 address from your PS5 settings.")
        self.init(origin: "http://\(host):8082", progress: progress)
    }

    init(origin: String, progress: @escaping ProgressHandler = { _, _ in }) {
        self.origin = origin
        self.progress = progress
    }

    private func request(_ path: String, post: Bool, upload: Document? = nil, target: URL? = nil) async throws -> Exchange.Reply {
        guard path.hasPrefix("/api/"), let url = URL(string: origin + path) else { throw SaveError("Invalid request.") }
        try require(url.absoluteString.utf8.count < 2048, "The request is too long.")
        var request = URLRequest(url: url, timeoutInterval: path == "/api/users" ? 5 : 90)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if path.hasPrefix("/api/cloud/") {
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue("1", forHTTPHeaderField: "X-Garlic-Local")
        }
        if post || upload != nil {
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            if upload == nil { request.httpBody = Data() }
        }
        let reply = try await Exchange.run(request, upload: upload, target: target, progress: progress)
        if reply.status != 200 {
            let message = (try? JSON(reply.data))?.text("error") ?? ""
            throw SaveError(isBlank(message) ? "SaveMgr returned HTTP \(reply.status)." : String(message.prefix(200)))
        }
        return reply
    }

    @discardableResult
    public func json(_ path: String, post: Bool = false, upload: Document? = nil) async throws -> JSON {
        try JSON(try await request(path, post: post, upload: upload).data).check()
    }

    public func profiles() async throws -> JSON { try await json("/api/users") }

    public func load(users: JSON? = nil) async throws -> Library {
        var list = users
        if list == nil { list = try await profiles() }
        return try library(users: list!, saves: try await json("/api/saves"))
    }

    public func status() async throws -> Bool { try await json("/api/status").bool("mounted") }
    public func unmount() async throws { try await json("/api/unmount") }

    /// Saves are addressed by position, so confirm the position still means the same save.
    public func verify(_ save: Save, _ message: String = "The library changed. Refresh and select the save again.") async throws {
        let saves = try await load().saves
        try require(saves.indices.contains(save.index) && saves[save.index] == save, message)
    }

    public func mount(_ save: Save) async throws -> [Entry] {
        try require(!(try await status()), "A save is already mounted. Finish it before opening another save.")
        try await verify(save)
        let data = try await json("/api/mount?idx=\(save.index)")
        if data.text("title_id") != save.titleId || data.text("save_name") != save.name {
            try await unmount()
            throw SaveError("The library changed. Refresh and select the save again.")
        }
        return try entries(data)
    }

    public func files() async throws -> [Entry] { try entries(try await json("/api/files")) }

    private func entries(_ data: JSON) throws -> [Entry] {
        try data.objects("files").filter { !$0.bool("dir") }
            .map { Entry(name: try $0.string("name"), size: $0.int("size")) }
    }

    /// SaveMgr streams most ZIPs without a length, so look for the archive's end record instead.
    private static func checkArchive(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size > 65557 ? size - 65557 : 0)
        let end = try handle.readToEnd() ?? Data()
        let record = end.range(of: Data([80, 75, 5, 6]), options: .backwards)
        try require(record.map { end.distance(from: $0.lowerBound, to: end.endIndex) >= 22 } ?? false, "Incomplete ZIP archive.")
    }

    public func download(_ path: String, to target: URL, post: Bool = false, zip: Bool = false) async throws {
        do {
            let reply = try await request(path, post: post, target: target)
            if reply.contentType.lowercased().hasPrefix("application/json") {
                try JSON(reply.data).check()
                throw SaveError("SaveMgr returned a status instead of a file.")
            }
            try require(Exchange.isFile(reply.contentType), "Unexpected file response.")
            try require(reply.received > 0 && (reply.expected < 0 || reply.expected == reply.received), "Incomplete transfer.")
            if zip { try Self.checkArchive(target) }
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    public func cloud(_ action: String, _ profile: Profile, id: String = "") -> String {
        "/api/cloud/garlicsaves/\(action)?uid=\(query(profile.id))&id=\(query(id))"
    }

    public func online(_ profile: Profile, catalog: Bool, search: String, page: Int) async throws -> OnlineList {
        let args = try JSONSerialization.data(withJSONObject: ["q": search, "platform": "", "page": page] as [String: Any],
                                              options: [.sortedKeys, .withoutEscapingSlashes])
        let path = catalog ? cloud("dbcatalog", profile, id: String(decoding: args, as: UTF8.self)) : cloud("list", profile)
        let data = try await json(path, post: true)
        if !data.bool("connected", default: true) { return .disconnected }
        let rows: [OnlineSave]
        let info: String
        if catalog {
            rows = try data.objects("entries").filter { matches($0.text("title_id"), "(CUSA|PPSA)[0-9]{5}") }.map {
                let titleId = $0.text("title_id")
                let title = $0.text("title")
                return OnlineSave(id: try $0.string("id"), title: isBlank(title) ? titleId : title, titleId: titleId,
                                  detail: $0.text("description"), score: Int($0.int("score")))
            }
            info = "Community saves"
        } else {
            rows = try data.objects("backups").filter { $0.text("state") == "ready" }.map {
                OnlineSave(id: try $0.string("id"), title: try $0.string("name"), titleId: $0.text("title_id"),
                           detail: sizeText($0.int("size_bytes")), score: 0)
            }
            info = "\(sizeText(data.int("used"))) of \(sizeText(data.int("quota"))) used"
        }
        return OnlineList(connected: true, entries: rows, more: data.bool("has_next"), info: info)
    }

    public func backup(_ save: Save) async throws {
        try await verify(save)
        try await json("/api/cloud/upload?idx=\(save.index)&mode=enc", post: true)
        for _ in 0..<300 {
            let state = try await json("/api/cloud/status")
            if !state.bool("running") {
                if state.bool("last_ok") { return }
                let message = state.text("last_error")
                throw SaveError(isBlank(message) ? "Backup failed. Check the PS5 backup settings." : message)
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        throw SaveError("The backup is still running. Check the console.")
    }

}
