import XCTest
import ZIPFoundation
@testable import GarlicCore

private func parse(_ text: String) throws -> JSON { try JSON(Data(text.utf8)) }

/// A valid archive without entries: only the end record.
private let emptyZip = Data([80, 75, 5, 6] + [UInt8](repeating: 0, count: 18))

/// XCTAssertThrowsError does not accept async expressions.
private func assertThrows<T>(_ message: String? = nil, _ action: () async throws -> T,
                             file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await action()
        XCTFail("Expected an error", file: file, line: line)
    } catch {
        if let message { XCTAssertEqual((error as? SaveError)?.message, message, file: file, line: line) }
    }
}

class TemporaryFolderTestCase: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func document(_ name: String, _ data: Data) throws -> Document {
        let url = folder.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        return try Document(name: name, url: url)
    }

    func fixture(_ names: [String], content: Data = Data([1, 2, 3])) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString + ".zip")
        let zip = try Archive(url: url, accessMode: .create)
        for name in names {
            try zip.addEntry(with: name, type: .file, uncompressedSize: Int64(content.count),
                             compressionMethod: .deflate) { position, size in
                content.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }
}

final class ManagerTests: XCTestCase {
    func testDiscoversOnlyPs5OnLocalNetwork() {
        let reply = "HTTP/1.1 200 OK\r\nhost-name:Living room\r\nhost-type:PS5\r\n"
        XCTAssertEqual(Discovery.parse(host: "192.168.0.2", reply: reply), Console(host: "192.168.0.2", label: "Living room"))
        XCTAssertNil(Discovery.parse(host: "192.168.0.2", reply: reply.replacingOccurrences(of: "PS5", with: "PS4")))
        XCTAssertNil(Discovery.parse(host: "192.168.0.2", reply: reply.replacingOccurrences(of: "200", with: "620")))
        XCTAssertNil(Discovery.parse(host: "192.167.0.107", reply: reply))
        XCTAssertNil(Discovery.parse(host: "10.0.0.1", reply: "unrelated response"))
    }

    func testAcceptsOnlyPrivateAddresses() {
        for value in ["10.0.0.1", "172.16.0.1", "172.31.255.255", "192.168.1.2"] { XCTAssertTrue(privateAddress(value), value) }
        for value in ["", "8.8.8.8", "172.32.0.1", "192.168.1.2:8082", "192.168.0.2@host", "192.168.0.999",
                      "192.168.01.2", "192.168.1", "192.168.1.2\n", "١٠.0.0.1"] {
            XCTAssertFalse(privateAddress(value), value)
        }
    }

    func testLibraryKeepsOriginalConsoleIndex() throws {
        let result = try library(users: parse(#"{"users":[{"id":"profile1","name":"User"}]}"#), saves: parse("""
        {"saves":[
            {"uid":"profile2","type":"ps5","title_id":"PPSA00001","save_name":"slot1"},
            {"uid":"profile1","type":"ps4","title_id":"CUSA00001","save_name":"slot2","usb":true},
            {"uid":"profile1","type":"ps5","title_id":"PPSA00002","save_name":"slot3","backup":true}
        ]}
        """))
        let filtered = result.saves.filter { $0.user == result.profiles[0].id }
        XCTAssertEqual(filtered.map(\.index), [1, 2])
        XCTAssertEqual(filtered.map(\.source), ["USB", "Backup"])
        XCTAssertEqual(filtered[0].title, "CUSA00001")
        XCTAssertEqual(filtered[0].platform, "PS4")
    }

    func testJsonErrorsAndCloudPaths() throws {
        XCTAssertThrowsError(try parse(#"{"error":"No save mounted"}"#).check())
        XCTAssertThrowsError(try parse(#"{"ok":false}"#).check())
        XCTAssertNoThrow(try parse(#"{"ok":true,"error":""}"#).check())
        XCTAssertThrowsError(try parse("[]"))
        let api = try SaveMgr(host: "192.168.0.1")
        XCTAssertEqual(api.cloud("dbdownload", Profile(id: "abcd1234", name: "Test"), id: "12:PPSA00001"),
                       "/api/cloud/garlicsaves/dbdownload?uid=abcd1234&id=12%3APPSA00001")
        XCTAssertEqual(query("slot one/name&"), "slot%20one%2Fname%26")
        XCTAssertThrowsError(try SaveMgr(host: "8.8.8.8"))
    }

    func testSizes() {
        XCTAssertEqual(sizeText(12), "12 B")
        XCTAssertEqual(sizeText(1536), "1.5 KB")
        XCTAssertEqual(sizeText(536_870_912), "512.0 MB")
    }
}

final class ArchiveTests: TemporaryFolderTestCase {
    func testSeparatedSlots() throws {
        let zip = try fixture(["first/sce_sys/param.sfo", "first/save", "second/sce_sys/param.sfo", "second/save"])
        let slots = try inspectArchive(zip)
        XCTAssertEqual(slots.map(\.label), ["first", "second"])
        XCTAssertEqual(slots[0].files, ["first/sce_sys/param.sfo", "first/save"])
    }

    func testRootSlot() throws {
        let slots = try inspectArchive(fixture(["sce_sys/param.sfo", "save"]))
        XCTAssertEqual(slots.map(\.label), ["Save folder"])
        XCTAssertEqual(slots[0].files.count, 2)
    }

    func testPairedPs4Images() throws {
        let slots = try inspectArchive(fixture(["CUSA00001/sdimg_slot", "CUSA00001/slot.bin"]))
        XCTAssertEqual(slots.map(\.label), ["sdimg_slot"])
        XCTAssertEqual(slots[0].files.count, 2)
        XCTAssertEqual(slots[0].directory, "CUSA00001")
    }

    func testRejectsUnsafePathsOrphansAndDuplicates() throws {
        for names in [["../save/sce_sys/param.sfo"], ["/sce_sys/param.sfo"], ["slot/sce_sys/param.sfo", "slot/a\\b"],
                      ["slot/sce_sys/param.sfo", "orphan"], ["sce_sys/param.sfo", "Save", "save"], ["notes.txt"]] {
            let zip = try fixture(names)
            XCTAssertThrowsError(try inspectArchive(zip), "\(names)")
        }
        XCTAssertThrowsError(try inspectArchive(document("x.zip", Data("not a zip".utf8)).url))
    }
}

final class ConnectionTests: XCTestCase {
    private let offline = SaveError("offline", unreachable: true)

    func testConnectsImmediatelyOrAfterStartup() async throws {
        var attempts = 0, waits = 0
        let result = try await waitForProfiles(read: {
            attempts += 1
            if attempts == 1 { throw offline }
            return try parse(#"{"users":[]}"#)
        }, waiting: { waits += 1 }, pause: {})
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(waits, 1)
        XCTAssertTrue(result.has("users"))
    }

    func testDoesNotRetryBadResponsesOrCancellation() async {
        await assertThrows("Unexpected response") {
            try await waitForProfiles(read: { throw SaveError("Unexpected response") }, waiting: { XCTFail() })
        }
        var attempts = 0
        await assertThrows {
            try await waitForProfiles(read: { attempts += 1; throw offline }, waiting: {}, pause: { throw CancellationError() })
        }
        XCTAssertEqual(attempts, 1)
    }

    func testRetriesAreBounded() async {
        var attempts = 0
        await assertThrows("offline") {
            try await waitForProfiles(read: { attempts += 1; throw offline }, waiting: {}, pause: {})
        }
        XCTAssertEqual(attempts, 23)
        attempts = 0
        await assertThrows("offline") {
            try await waitForProfiles(read: { attempts += 1; throw offline }, waiting: {}, pause: {}, limit: 0)
        }
        XCTAssertEqual(attempts, 1)
    }
}

final class TransferTests: TemporaryFolderTestCase {
    private var server: ConsoleServer!
    private let profile = Profile(id: "p1", name: "User")
    private static let saves = #"{"saves":[{"uid":"p1","type":"ps5","title_id":"PPSA00001","save_name":"slot1"}]}"#

    /// Routes shared by most tests. `extra` is consulted first.
    private func start(_ extra: @escaping @Sendable (ConsoleServer.Request) -> ConsoleServer.Reply?) -> SaveMgr {
        server = ConsoleServer { request in
            if let reply = extra(request) { return reply }
            switch request.path.components(separatedBy: "?")[0] {
            case "/api/users": return .json(#"{"users":[{"id":"p1","name":"User"}]}"#)
            case "/api/saves": return .json(Self.saves)
            case "/api/status": return .json(#"{"mounted":false}"#)
            case "/api/transfer_begin": return .json(#"{"ok":true,"id":"0123456789abcdef"}"#)
            default: return .json(#"{"ok":true}"#)
            }
        }
        return SaveMgr(origin: server.origin)
    }

    override func tearDown() {
        server?.stop()
        super.tearDown()
    }

    func testUploadStreamsFileWithLength() async throws {
        let api = start { _ in nil }
        let body = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0) })
        try await api.json("/api/upload_file?name=save", upload: try document("save", body))
        let request = server.requests[0]
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["content-length"], "3000000")
        XCTAssertNil(request.headers["expect"])
        XCTAssertEqual(request.body, body)
    }

    func testUploadsEmptyFile() async throws {
        let api = start { _ in nil }
        try await api.json("/api/upload_file?name=empty", upload: try document("empty", Data()))
        XCTAssertEqual(server.requests[0].method, "POST")
        XCTAssertEqual(server.requests[0].headers["content-length"], "0")
    }

    func testDownloadWritesFileAndRejectsStatus() async throws {
        let body = Data(repeating: 7, count: 2_000_000)
        let api = start { request in
            switch request.path {
            case "/api/download": return .file(body)
            case "/api/empty": return .file(Data())
            case "/api/failed": return .json(#"{"error":"No save mounted"}"#)
            case "/api/page": return ConsoleServer.Reply(type: "text/html", body: Data("<p>".utf8))
            case "/api/short":
                var reply = ConsoleServer.Reply.file(Data([1, 2]))
                reply.length = 10
                return reply
            case "/api/denied": return .json(#"{"error":"Denied"}"#, status: 403)
            default: return nil
            }
        }
        let target = folder.appendingPathComponent("result")
        try await api.download("/api/download", to: target)
        XCTAssertEqual(try Data(contentsOf: target), body)
        await assertThrows("No save mounted") { try await api.download("/api/failed", to: target) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        await assertThrows("Unexpected file response.") { try await api.download("/api/page", to: target) }
        await assertThrows("Incomplete transfer.") { try await api.download("/api/empty", to: target) }
        await assertThrows { try await api.download("/api/short", to: target) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        await assertThrows("Denied") { try await api.download("/api/denied", to: target) }
    }

    func testDetectsTruncatedArchives() async throws {
        let api = start { request in
            switch request.path {
            case "/api/good": return .file(Data(repeating: 1, count: 100_000) + emptyZip)
            case "/api/cut": return .file(Data(repeating: 1, count: 100_000) + emptyZip.dropLast())
            case "/api/none": return .file(Data([1, 2, 3]))
            default: return nil
            }
        }
        let target = folder.appendingPathComponent("a.zip")
        try await api.download("/api/good", to: target, zip: true)
        await assertThrows("Incomplete ZIP archive.") { try await api.download("/api/cut", to: target, zip: true) }
        await assertThrows("Incomplete ZIP archive.") { try await api.download("/api/none", to: target, zip: true) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testCloudRequestsCarryLocalHeaders() async throws {
        let api = start { request in
            request.path.contains("dbcatalog") ? .json("""
            {"connected":true,"has_next":true,"entries":[
              {"id":5,"title":"","title_id":"PPSA00001","description":"Done","score":3},
              {"id":"6","title":"Bad","title_id":"other"}]}
            """) : nil
        }
        let list = try await api.online(profile, catalog: true, search: "a b", page: 2)
        XCTAssertEqual(list.entries, [OnlineSave(id: "5", title: "PPSA00001", titleId: "PPSA00001", detail: "Done", score: 3)])
        XCTAssertTrue(list.more)
        let request = server.requests[0]
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["content-length"], "0")
        XCTAssertEqual(request.headers["origin"], server.origin)
        XCTAssertEqual(request.headers["x-garlic-local"], "1")
        let id = request.path.components(separatedBy: "&id=")[1].removingPercentEncoding
        XCTAssertEqual(id, #"{"page":2,"platform":"","q":"a b"}"#)
    }

    func testMountRefusesChangedLibrary() async throws {
        let api = start { _ in nil }
        let save = try await api.load().saves[0]
        let moved = Save(index: 0, title: "Other", titleId: "PPSA00002", name: "slot9", user: "p1",
                         platform: "PS5", usb: false, backup: false)
        await assertThrows { try await api.mount(moved) }
        XCTAssertFalse(server.paths.contains { $0.hasPrefix("/api/mount") })
        // A mismatched reply closes the wrong save again.
        await assertThrows { try await api.mount(save) }
        XCTAssertEqual(server.paths.last, "/api/unmount")
    }

    func testConvertUsesTransferAndCancelsOnFailure() async throws {
        let api = start { $0.path == "/api/download" ? .file(emptyZip) : nil }
        let image = try document("slot one", Data([1, 2]))
        try await api.convert(.decrypt, [image], profile: profile, account: "", to: folder.appendingPathComponent("a"))
        XCTAssertEqual(server.paths, ["/api/transfer_begin", "/api/status", "/api/decrypt_upload?name=slot%20one",
                                      "/api/download", "/api/unmount", "/api/transfer_end"])
        XCTAssertNil(server.requests[0].headers["x-garlic-transfer"])
        XCTAssertTrue(server.requests.dropFirst().allSatisfy { $0.headers["x-garlic-transfer"] == "0123456789abcdef" })
        server.stop()

        let failing = start { $0.path.hasPrefix("/api/resign?") ? .json(#"{"error":"Bad image"}"#) : nil }
        await assertThrows("Bad image") {
            try await failing.convert(.resign, [image], profile: self.profile, account: "0123456789abcdef",
                                      to: self.folder.appendingPathComponent("b"))
        }
        XCTAssertEqual(server.paths.last, "/api/transfer_cancel")
    }

    func testRejectsMismatchedSelection() throws {
        let image = try document("sdimg_slot", Data([1])), key = try document("slot.bin", Data([1]))
        let other = try document("other.bin", Data([1])), zip = try document("a.zip", Data([1]))
        XCTAssertEqual(try SaveMgr.pair(.decrypt, [key, image], account: "").key, key)
        XCTAssertThrowsError(try SaveMgr.pair(.decrypt, [image, other], account: ""))
        XCTAssertThrowsError(try SaveMgr.pair(.decrypt, [key], account: ""))
        XCTAssertThrowsError(try SaveMgr.pair(.decrypt, [image, zip], account: ""))
        XCTAssertThrowsError(try SaveMgr.pair(.encrypt, [image], account: ""))
        XCTAssertNoThrow(try SaveMgr.pair(.encrypt, [zip], account: ""))
        XCTAssertThrowsError(try SaveMgr.pair(.resign, [image], account: "xyz"))
    }

    func testStagesDecryptedSlot() async throws {
        let api = start {
            $0.path.hasPrefix("/api/import_check") ? .json(#"{"title_id":"CUSA00001","dir_name":"slot","exists":true}"#) : nil
        }
        let zip = try fixture(["CUSA00001/sce_sys/param.sfo", "CUSA00001/a b", "CUSA00001/chives.json", "CUSA00001/ps5key"])
        let slot = try inspectArchive(zip)[0]
        let result = try await api.stageArchive(zip, slot: slot, profile: profile, titleId: nil, work: folder)
        XCTAssertTrue(result.bool("exists"))
        XCTAssertEqual(server.paths, ["/api/status", "/api/create_pfs?size=6&ps4=1",
                                      "/api/upload_file?name=sce_sys%2Fparam.sfo", "/api/upload_file?name=a%20b",
                                      "/api/import_check?uid=p1"])
        XCTAssertTrue(server.requests[1...3].allSatisfy { $0.body == Data([1, 2, 3]) })
        await assertThrows("The save belongs to a different game.") {
            try await api.stageArchive(zip, slot: slot, profile: self.profile, titleId: "CUSA00002", work: self.folder)
        }
    }

    func testStagesPs4ImageWithKey() async throws {
        let api = start {
            $0.path.hasPrefix("/api/import_encrypted") ? .json(#"{"title_id":"CUSA00001","dir_name":"slot"}"#) : nil
        }
        let zip = try fixture(["CUSA00001/sdimg_slot", "CUSA00001/slot.bin"])
        _ = try await api.stageArchive(zip, slot: try inspectArchive(zip)[0], profile: profile, titleId: "CUSA00001", work: folder)
        XCTAssertEqual(server.paths, ["/api/status", "/api/status", "/api/upload_key", "/api/import_encrypted?uid=p1&ps4=1"])
    }

    func testUnreachableConsoleIsRetryable() async throws {
        let api = start { _ in nil }
        server.stop()
        do {
            _ = try await api.profiles()
            XCTFail("Expected an error")
        } catch { XCTAssertEqual((error as? SaveError)?.unreachable, true, "\(error)") }
        server = nil
    }
}

final class GameTests: XCTestCase {
    func testGroupsSavesByGame() {
        func save(_ index: Int, _ title: String, _ id: String, usb: Bool = false, backup: Bool = false) -> Save {
            Save(index: index, title: title, titleId: id, name: "slot\(index)", user: "p1", platform: "PS5", usb: usb, backup: backup)
        }
        let result = games([save(0, "zeta", "PPSA00002"), save(1, "Alpha", "PPSA00001", usb: true),
                            save(2, "Alpha", "PPSA00001", backup: true), save(3, "Alpha", "PPSA00001"),
                            save(4, "Alpha", "CUSA00001"), save(5, "Alpha", "PPSA00001")])
        XCTAssertEqual(result.map(\.id), ["CUSA00001", "PPSA00001", "PPSA00002"])
        XCTAssertEqual(result[1].saves.map(\.index), [3, 5, 2, 1])
        XCTAssertEqual(games([]), [])
    }
}

/// Builds a param.sfo with the given text values and one number.
private func sfo(_ values: [(String, String)]) -> Data {
    func little(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(value >> (8 * $0) & 255) } }
    var keys: [UInt8] = [], data: [UInt8] = [], index: [UInt8] = []
    let rows = values.map { ($0.0, Array($0.1.utf8) + [0], 0x0204) } + [("SAVEDATA_BLOCKS", little(65, 4), 0x0404)]
    for (key, value, format) in rows {
        index += little(keys.count, 2) + little(format, 2) + little(value.count, 4) + little(value.count, 4) + little(data.count, 4)
        keys += Array(key.utf8) + [0]
        data += value
    }
    let start = 20 + index.count
    return Data([0, 0x50, 0x53, 0x46, 1, 1, 0, 0] + little(start, 4) + little(start + keys.count, 4) +
        little(rows.count, 4) + index + keys + data)
}

final class DetailsTests: XCTestCase {
    private let files = [Entry(name: "sce_sys/param.sfo", size: 900), Entry(name: "sce_sys/icon0.png", size: 3)]

    func testReadsTextFromSfo() {
        let data = sfo([("MAINTITLE", "Pokémon"), ("SUBTITLE", "Slot 2")])
        XCTAssertEqual(sfoTexts(data), ["MAINTITLE": "Pokémon", "SUBTITLE": "Slot 2"])
        XCTAssertEqual(sfoTexts(Data(repeating: 0, count: 900)), [:])
        // Damaged files must not crash, wherever they are cut or changed.
        for size in 0..<data.count { _ = sfoTexts(data.prefix(size)) }
        for index in 4..<data.count {
            var broken = data
            broken[index] = 255
            _ = sfoTexts(broken)
        }
    }

    func testDescribesMountedSave() async {
        let text = sfo([("MAINTITLE", "Game"), ("SUBTITLE", "Game"), ("DETAIL", " Chapter 4\n")])
        let server = ConsoleServer {
            $0.path == "/api/icon" ? ConsoleServer.Reply(type: "image/png", body: Data([1, 2, 3])) : .file(text)
        }
        defer { server.stop() }
        let details = await SaveMgr(origin: server.origin).details(files)
        XCTAssertEqual(details, SaveDetails(lines: ["Game", "Chapter 4"], picture: Data([1, 2, 3])))
        XCTAssertEqual(server.paths, ["/api/download_file?name=sce_sys%2Fparam.sfo", "/api/icon"])
    }

    func testMissingDetailsAreNotErrors() async {
        let server = ConsoleServer { $0.path == "/api/icon" ? .json("{}", status: 404) : .json(#"{"error":"File not found"}"#) }
        defer { server.stop() }
        let api = SaveMgr(origin: server.origin), none = SaveDetails(lines: [], picture: nil)
        let empty = await api.details([])
        XCTAssertEqual(empty, none)
        XCTAssertEqual(server.paths, [])
        let failed = await api.details(files)
        XCTAssertEqual(failed, none)
    }
}

final class DescriptionTests: XCTestCase {
    func testFormatsTextAndPreservesLineBreaks() {
        let source = "**Level 100**\n- *Coins*\n- `slot 1`\n- ~~Old save~~"
        let full = formatDescription(source, preview: false)
        XCTAssertEqual(full.text, "Level 100\n• Coins\n• slot 1\n• Old save")
        XCTAssertEqual(full.runs.filter { !$0.style.isEmpty }.map(\.style), [.bold, .italic, .code, .strike])
        XCTAssertEqual(formatDescription(source, preview: true).text, "Level 100 • Coins • slot 1 • Old save")
    }

    func testRespectsExplicitLinksAndKeepsMediaInert() {
        let source = "[Guide](https://example.org) ![Cover](https://example.org/image.png) [Bad](javascript:alert(1))"
        let full = formatDescription(source, preview: false)
        XCTAssertEqual(full.links, ["https://example.org"])
        XCTAssertEqual(full.text, "Guide Cover Bad")
        XCTAssertEqual(formatDescription("<b>Text</b>", preview: false).text, "<b>Text</b>")
        XCTAssertEqual(formatDescription("[x](https://user@example.org)", preview: false).links, [])
    }

    func testKeepsOrderedListsAndHeadings() {
        XCTAssertEqual(formatDescription("# Details\n\n3. First\n4. Second", preview: false).text,
                       "Details\n3. First\n4. Second")
        XCTAssertEqual(formatDescription("> Quoted\n\nAfter \"it\"", preview: false).text, "❯ Quoted\nAfter \"it\"")
    }
}
