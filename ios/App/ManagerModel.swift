import GarlicCore
import SwiftUI
import UIKit

enum ManagerTab: String, CaseIterable {
    case library = "Library", online = "Online", settings = "Settings"
    case tools = "Tools"
}

struct Confirmation {
    let title: String
    let message: String
    var destructive = false
    let action: () -> Void
}

struct TransferProgress: Equatable {
    let count: Int64
    let size: Int64
}

/// The one system file picker on screen, if any.
struct PickerRequest: Identifiable {
    let id = UUID()
    let multiple: Bool
    let zip: Bool
    let picked: ([URL]) -> Void
}

/// A finished download waiting for the share sheet.
struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

@MainActor
final class ManagerModel: ObservableObject {
    @Published var progress: TransferProgress?
    @Published var consoles: [Console] = []
    @Published var searching = false
    @Published var busy = ""
    @Published private(set) var waitingForManager = false
    @Published var error: String?
    @Published var notice: String?
    @Published var confirmation: Confirmation?
    @Published var console: Console?
    @Published var profile: Profile?
    @Published var library = Library(profiles: [], saves: [])
    @Published var tab = ManagerTab.library
    @Published var search = ""
    @Published var platform = "All"
    @Published var source = "All"
    @Published var selected: Save?
    @Published var mounted = false
    @Published var files: [Entry] = []
    @Published private(set) var details: SaveDetails?
    @Published var tool: Tool?
    @Published private(set) var chosen: [Document] = []
    @Published var account = ""
    @Published var online: OnlineList?
    @Published var catalog = true
    @Published var onlineQuery = ""
    @Published var page = 1
    @Published var code: String?
    @Published var usb: [Int]?
    @Published var slots: [Slot]?
    @Published var importing = false
    @Published var picker: PickerRequest?
    @Published var export: ExportedFile?
    @Published var lastHost: String

    private let defaults = UserDefaults.standard
    private var api: SaveMgr!
    private var connection: Task<Void, Never>?
    private var archive: URL?
    private var archiveTitle: String?

    init() {
        lastHost = defaults.string(forKey: "host") ?? ""
        Workspace.reset()
        #if DEBUG
        // Lets check-launch.sh drive a real connection in the simulator.
        if let host = defaults.string(forKey: "connect") {
            connect(Console(host: host, label: "PS5"))
            if defaults.bool(forKey: "browse") {
                Task {
                    await connection?.value
                    if let save = library.saves.first { open(save); mount() }
                }
            }
            return
        }
        #endif
        discover()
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

    private func detached<T: Sendable>(_ block: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated, operation: block).value
    }

    // MARK: Console

    func discover() {
        guard !searching else { return }
        searching = true
        let host = lastHost
        Task {
            consoles = await Task.detached { Discovery.discover(lastHost: host) }.value
            searching = false
        }
    }

    func cancelConnection() { connection?.cancel() }

    func connect(_ target: Console) {
        connection = work("Connecting to \(target.label)") { [self] in
            let client = try SaveMgr(host: target.host) { count, size in
                Task { @MainActor [weak self] in
                    guard let self, !self.busy.isEmpty else { return }
                    self.progress = TransferProgress(count: count, size: size)
                }
            }
            defer { waitingForManager = false }
            let users: JSON
            do {
                users = try await waitForProfiles(read: { try await client.profiles() }, waiting: {
                    self.waitingForManager = true
                    self.busy = "Waiting for SaveMgr"
                })
            } catch let error as SaveError where error.unreachable {
                throw SaveError("SaveMgr did not respond. Check the console, and allow Local Network access for GarlicSaveMgr in iOS Settings.")
            }
            waitingForManager = false
            busy = "Loading your saves"
            let loaded = try await client.load(users: users)
            try Task.checkCancellation()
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
        discardArchive()
        console = nil
        selected = nil
        profile = nil
        online = nil
        code = nil
        closeTool()
        account = ""
        discover()
    }

    func select(_ value: Profile) {
        profile = value
        defaults.set(value.id, forKey: "profile")
        selected = nil
        online = nil
        code = nil
        account = ""
        closeTool()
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
        closeTool()
        if value == .online && online == nil { loadOnline() }
    }

    // MARK: Saves

    func open(_ save: Save) {
        guard !mounted else { return }
        files = []
        details = nil
        selected = save
    }

    func mount() {
        guard let save = selected else { return }
        work("Opening save") { [self] in
            files = try await api.mount(save)
            mounted = true
            details = await api.details(files)
        }
    }

    func finishMount() {
        work("Closing save") { [self] in
            try await api.unmount()
            mounted = false
            files = []
            details = nil
            selected = nil
            notice = "Save closed."
        }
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

    func usbList() {
        work("Checking USB drives") { [self] in
            let list = try await api.json("/api/usb_list").ints("usb")
            if list.isEmpty { throw SaveError("No USB drive found on your PS5.") }
            usb = list
        }
    }

    func dumpUsb(_ drive: Int) {
        guard let save = selected else { return }
        usb = nil
        work("Copying to USB") { [self] in
            try await api.verify(save)
            try await api.json("/api/dump_usb?idx=\(save.index)&usb=\(drive)")
            notice = "Saved to USB \(drive)."
        }
    }

    func importUsb(_ save: Save) {
        guard let user = profile else { return }
        confirmation = Confirmation(title: "Import from USB?", message: "\(save.title) · \(save.name) to \(user.name)") { [self] in
            work("Importing from USB") { [self] in
                try await api.verify(save)
                let result = try await api.json("/api/import_usb_save?idx=\(save.index)&uid=\(query(user.id))")
                try await reload()
                selected = nil
                notice = result.text("warning").isEmpty ? "USB save imported." : result.text("warning")
            }
        }
    }

    func delete(_ save: Save) {
        confirmation = Confirmation(
            title: "Delete this save?",
            message: "\(save.title) · \(save.name)\nThis permanently removes the selected save from \(save.source).",
            destructive: true
        ) { [self] in
            work("Deleting save") { [self] in
                try await api.verify(save, "The library changed. Refresh before deleting.")
                try await api.json("/api/delete_save?idx=\(save.index)")
                selected = nil
                try await reload()
                notice = "Save deleted."
            }
        }
    }

    // MARK: Files in a mounted save

    func delete(_ entry: Entry) {
        confirmation = Confirmation(title: "Delete this file?", message: "Remove \(entry.name) from the mounted save?",
                                    destructive: true) { [self] in
            work("Deleting file") { [self] in
                try await api.json("/api/delete_file?name=\(query(entry.name))")
                try await reloadFiles(changed: entry.name)
            }
        }
    }

    private func reloadFiles(changed name: String) async throws {
        files = try await api.files()
        if name.hasPrefix("sce_sys/") { details = await api.details(files) }
    }

    func addFile() { pick { self.upload($0[0], as: nil) } }

    func replace(_ entry: Entry) {
        confirmation = Confirmation(title: "Replace file?", message: "Choose a replacement for \(entry.name).") { [self] in
            pick { self.upload($0[0], as: entry.name) }
        }
    }

    private func upload(_ doc: Document, as replaced: String?) {
        work("Uploading file") { [self] in
            defer { Workspace.discard(doc.url) }
            let name = replaced ?? doc.name
            if !safePath(name) { throw SaveError("Invalid file name.") }
            if replaced == nil, try await api.json("/api/file_exists?name=\(query(name))").bool("exists") {
                throw SaveError("This file already exists. Select it to replace it.")
            }
            try await api.json("/api/upload_file?name=\(query(name))", upload: doc)
            try await reloadFiles(changed: name)
            notice = "Uploaded to the mounted save. Close the save to finish."
        }
    }

    // MARK: Pickers

    private func pick(multiple: Bool = false, zip: Bool = false, _ use: @escaping ([Document]) -> Void) {
        picker = PickerRequest(multiple: multiple, zip: zip) { [self] urls in
            picker = nil
            do {
                let docs = try urls.map { url -> Document in
                    let file = try Workspace.adopt(url)
                    return try Document(name: file.lastPathComponent, url: file)
                }
                if !docs.isEmpty { use(docs) }
            } catch { self.error = "Could not read this file." }
        }
    }

    // MARK: Tools

    func openTool(_ value: Tool) {
        discardChosen()
        tool = value
    }

    func closeTool() {
        discardChosen()
        tool = nil
    }

    private func discardChosen() {
        chosen.forEach { Workspace.discard($0.url) }
        chosen = []
    }

    func chooseFiles() {
        pick(multiple: true) { [self] docs in
            discardChosen()
            chosen = docs
        }
    }

    func runTool() {
        guard let action = tool, let user = profile, !chosen.isEmpty else { return }
        let docs = chosen
        let account = account
        work(action.label) { [self] in
            if action == .install {
                let preview = try await api.prepare(action, docs, profile: user, account: account)
                if preview.bool("sfo_zeroed") {
                    try await api.unmount()
                    throw SaveError("This save needs metadata recovery before import.")
                }
                importPreview(preview, user)
                return
            }
            let name: String
            switch action {
            case .decrypt: name = "decrypted.zip"
            case .encrypt: name = "encrypted.zip"
            default: name = docs.count == 2 ? "encrypted.zip" : "resigned-save"
            }
            let target = try Workspace.file(named: name)
            do { try await api.convert(action, docs, profile: user, account: account, to: target) } catch {
                Workspace.discard(target)
                throw error
            }
            export = ExportedFile(url: target)
        }
    }

    func useCurrentAccount() {
        work("Reading active account") { [self] in
            account = try await api.json("/api/account_current").string("account_id")
        }
    }

    // MARK: Confirming and importing

    func discardArchive() {
        slots = nil
        if let archive { Workspace.discard(archive) }
        archive = nil
        archiveTitle = nil
    }

    func chooseArchive() {
        pick(zip: true) { [self] docs in
            work("Checking ZIP") { [self] in
                discardArchive()
                try await preview(docs[0].url, titleId: nil)
            }
        }
    }

    func restore(_ row: OnlineSave) {
        let request = onlineRequest(row)
        work("Checking ZIP") { [self] in
            discardArchive()
            let target = try Workspace.file(named: "archive.zip")
            do { try await api.download(request.path, to: target, post: true, zip: true) } catch {
                Workspace.discard(target)
                throw error
            }
            try await preview(target, titleId: row.titleId)
        }
    }

    private func preview(_ file: URL, titleId: String?) async throws {
        do {
            slots = try await detached {
                if try Document(name: "", url: file).size > archiveLimit { throw SaveError("Choose a ZIP up to 512 MB.") }
                return try inspectArchive(file)
            }
            archive = file
            archiveTitle = titleId
        } catch {
            Workspace.discard(file)
            throw error
        }
    }

    func selectSlot(_ slot: Slot) {
        guard let user = profile, let archive else { return }
        work("Preparing \(slot.label)") { [self] in
            if try await api.status() { throw SaveError("Close the mounted save first.") }
            let folder = try Workspace.folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let result: JSON
            do {
                result = try await api.stageArchive(archive, slot: slot, profile: user, titleId: archiveTitle, work: folder)
            } catch {
                try? await api.unmount()
                throw error
            }
            discardArchive()
            importPreview(result, user)
        }
    }

    private func importPreview(_ preview: JSON, _ user: Profile) {
        importing = true
        let existing = preview.bool("exists")
        confirmation = Confirmation(
            title: existing ? "Replace save?" : "Install this save?",
            message: "\(preview.text("title_id")) · \(preview.text("dir_name"))\nProfile: \(user.name)" +
                (existing ? "\nThis will replace the existing slot." : ""),
            destructive: existing
        ) { [self] in
            work("Installing save") { [self] in
                let result = try await api.json("/api/import_finish?uid=\(query(user.id))")
                if result.bool("sfo_zeroed") { throw SaveError("The console requires metadata recovery.") }
                importing = false
                try await reload()
                notice = result.text("warning").isEmpty ? "Save imported." : result.text("warning")
                show(.library)
            }
        }
    }

    func cancelImport() {
        work("Cancelling import") { [self] in
            try await api.unmount()
            importing = false
        }
    }

    func cancelConfirmation() {
        confirmation = nil
        if importing { cancelImport() }
    }

    func confirm() {
        let action = confirmation?.action
        confirmation = nil
        action?()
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
