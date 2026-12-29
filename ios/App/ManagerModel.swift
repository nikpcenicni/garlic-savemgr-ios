import GarlicCore
import SwiftUI
import UIKit

enum ManagerTab: String, CaseIterable {
    case library = "Library", online = "Online", settings = "Settings"
}

struct TransferProgress: Equatable {
    let count: Int64
    let size: Int64
}

/// A finished download waiting for the share sheet.
struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

@MainActor
final class ManagerModel: ObservableObject {
    @Published var progress: TransferProgress?
    @Published var busy = ""
    @Published var error: String?
    @Published var notice: String?
    @Published var console: Console?
    @Published var profile: Profile?
    @Published var library = Library(profiles: [], saves: [])
    @Published var tab = ManagerTab.library
    @Published var search = ""
    @Published var platform = "All"
    @Published var source = "All"
    @Published var selected: Save?
    @Published var online: OnlineList?
    @Published var catalog = true
    @Published var onlineQuery = ""
    @Published var page = 1
    @Published var code: String?
    @Published var export: ExportedFile?
    @Published var lastHost: String

    private let defaults = UserDefaults.standard
    private var api: SaveMgr!

    init() {
        lastHost = defaults.string(forKey: "host") ?? ""
        Workspace.reset()
    }

    // MARK: Running operations

    @discardableResult
    private func work(_ label: String, _ operation: @escaping () async throws -> Void) -> Task<Void, Never>? {
        guard busy.isEmpty else { return nil }
        busy = label
        progress = nil
        let task = Task {
            // A locked or backgrounded app loses its sockets, which would interrupt a transfer.
            let app = UIApplication.shared
            app.isIdleTimerDisabled = true
            var background = UIBackgroundTaskIdentifier.invalid
            background = app.beginBackgroundTask {
                app.endBackgroundTask(background)
                background = .invalid
            }
            do {
                try await operation()
            } catch is CancellationError {
            } catch {
                self.error = String(error.localizedDescription.prefix(220))
            }
            busy = ""
            progress = nil
            app.isIdleTimerDisabled = false
            if background != .invalid { app.endBackgroundTask(background) }
        }
        return task
    }

    // MARK: Console

    func connect(_ target: Console) {
        work("Connecting to \(target.label)") { [self] in
            let client = try SaveMgr(host: target.host) { count, size in
                Task { @MainActor [weak self] in
                    guard let self, !self.busy.isEmpty else { return }
                    self.progress = TransferProgress(count: count, size: size)
                }
            }
            let loaded = try await client.load()
            api = client
            library = loaded
            profile = loaded.profiles.first { $0.id == defaults.string(forKey: "profile") } ?? loaded.profiles[0]
            lastHost = target.host
            defaults.set(target.host, forKey: "host")
            tab = .library
            search = ""
            selected = nil
            online = nil
            console = target
        }
    }

    func disconnect() {
        console = nil
        selected = nil
        profile = nil
        online = nil
        code = nil
    }

    func select(_ value: Profile) {
        profile = value
        defaults.set(value.id, forKey: "profile")
        selected = nil
        online = nil
        code = nil
        page = 1
        if tab == .online { loadOnline() }
    }

    private func reload() async throws {
        library = try await api.load()
        profile = library.profiles.first { $0.id == profile?.id } ?? library.profiles[0]
    }

    @discardableResult
    func refresh() -> Task<Void, Never>? {
        work("Refreshing saves") { [self] in
            try await reload()
            selected = nil
        }
    }

    func show(_ value: ManagerTab) {
        tab = value
        selected = nil
        if value == .online && online == nil { loadOnline() }
    }

    // MARK: Saves

    func open(_ save: Save) {
        selected = save
    }

    /// Downloads to temporary storage first, so a failed transfer never leaves a partial file in Files.
    func download(_ name: String, _ path: String, post: Bool = false, zip: Bool = true) {
        work("Downloading \(name)") { [self] in try await fetch(name, path, post: post, zip: zip) }
    }

    private func fetch(_ name: String, _ path: String, post: Bool, zip: Bool) async throws {
        let target = try Workspace.file(named: name)
        do { try await api.download(path, to: target, post: post, zip: zip) } catch {
            Workspace.discard(target)
            throw error
        }
        export = ExportedFile(url: target)
    }

    func exported(_ file: URL, completed: Bool) {
        export = nil
        Workspace.discard(file)
        if completed { notice = "Exported \(file.lastPathComponent)" }
    }

    func downloadRaw(_ save: Save) {
        let zip = save.platform == "PS4"
        let name = save.fileName + (zip ? ".zip" : "")
        work("Downloading \(name)") { [self] in
            try await api.verify(save)
            try await fetch(name, "/api/download_raw?idx=\(save.index)", post: false, zip: zip)
        }
    }

    func backup() {
        guard let save = selected else { return }
        work("Backing up save") { [self] in
            try await api.backup(save)
            notice = "Backup finished."
        }
    }

    // MARK: GarlicSaves

    private func fetchOnline(_ user: Profile) async throws {
        online = try await api.online(user, catalog: catalog, search: onlineQuery, page: page)
    }

    func loadOnline() {
        guard let user = profile else { return }
        work("Loading online saves") { [self] in try await fetchOnline(user) }
    }

    func showCatalog(_ value: Bool) {
        catalog = value
        online = nil
        page = 1
        code = nil
        loadOnline()
    }

    func searchOnline() {
        page = 1
        loadOnline()
    }

    func turnPage(_ offset: Int) {
        page = max(1, page + offset)
        loadOnline()
    }

    func link() {
        guard let user = profile else { return }
        work("Connecting to GarlicSaves") { [self] in
            code = try await api.json(api.cloud(catalog ? "dbconnect" : "connect", user), post: true).string("code")
        }
    }

    func checkLink() {
        guard let user = profile else { return }
        work("Checking approval") { [self] in
            let result = try await api.json(api.cloud(catalog ? "dbpoll" : "poll", user), post: true)
            if result.bool("pending") {
                notice = "Approve the code in your browser first."
            } else {
                code = nil
                try await fetchOnline(user)
            }
        }
    }

    private func onlineRequest(_ row: OnlineSave) -> (name: String, path: String) {
        catalog
            ? ("\(row.titleId)_\(row.id).zip", api.cloud("dbdownload", profile!, id: "\(row.id):\(row.titleId)"))
            : (row.title, api.cloud("download", profile!, id: row.id))
    }

    func onlineDownload(_ row: OnlineSave) {
        let request = onlineRequest(row)
        download(request.name, request.path, post: true, zip: catalog)
    }

    func unlink() {
        guard let user = profile else { return }
        work("Disconnecting GarlicSaves") { [self] in
            try await api.json(api.cloud(catalog ? "dbdisconnect" : "disconnect", user), post: true)
            online = .disconnected
            code = nil
        }
    }
}
