import Foundation
import ZIPFoundation

public struct Slot: Equatable, Sendable {
    public let directory: String
    public let files: [String]
    /// Set for encrypted PS4 images, which are paired with a .bin key.
    public let image: String?

    public init(directory: String, files: [String], image: String? = nil) {
        self.directory = directory
        self.files = files
        self.image = image
    }

    public var label: String { image.map(baseName) ?? (isBlank(directory) ? "Save folder" : directory) }
}

public let archiveLimit: Int64 = 536_870_912

private func openArchive(_ url: URL) throws -> Archive {
    do { return try Archive(url: url, accessMode: .read, pathEncoding: .utf8) } catch {
        throw SaveError("Choose a valid ZIP archive.")
    }
}

public func inspectArchive(_ url: URL) throws -> [Slot] {
    let zip = try openArchive(url)
    var names: [String] = []
    var size: UInt64 = 0
    for entry in zip where !entry.path.hasSuffix("/") {
        try require(safePath(entry.path), "Invalid path in the archive.")
        try require(entry.uncompressedSize <= UInt64(archiveLimit) && names.count < 4096, "Archive is too large.")
        size += entry.uncompressedSize
        try require(size <= UInt64(archiveLimit), "Expanded archive exceeds 512 MB.")
        names.append(entry.path)
    }
    try require(Set(names.map { $0.lowercased() }).count == names.count, "Duplicate archive entries.")

    let marker = "sce_sys/param.sfo"
    let slots: [Slot]
    let roots = names.filter { $0 == marker || $0.hasSuffix("/" + marker) }
        .map { $0 == marker ? "" : String($0.dropLast(marker.count + 1)) }
    if !roots.isEmpty {
        slots = roots.map { root in
            Slot(directory: root, files: names.filter { root.isEmpty || $0.hasPrefix(root + "/") })
        }
    } else {
        slots = names.filter { baseName($0).hasPrefix("sdimg_") && !$0.hasSuffix(".bin") }.map { image in
            let name = baseName(image)
            let path = String(image.dropLast(name.count))
            let key = path + name.dropFirst(6) + ".bin"
            return Slot(directory: path.hasSuffix("/") ? String(path.dropLast()) : path,
                        files: names.contains(key) ? [image, key] : [image], image: image)
        }
    }
    try require(!slots.isEmpty && slots.flatMap(\.files).sorted() == names.sorted(),
                "Choose a ZIP containing complete save slots only.")
    return slots
}

extension SaveMgr {
    /// Uploads one slot and returns the console's import preview. The save stays mounted
    /// until `/api/import_finish` or `unmount`. `work` holds one extracted file at a time.
    public func stageArchive(_ url: URL, slot: Slot, profile: Profile, titleId: String?, work: URL) async throws -> JSON {
        try require(!(try await status()), "Close the mounted save before importing.")
        let zip = try openArchive(url)
        var index: [String: ZIPFoundation.Entry] = [:]
        for entry in zip { index[entry.path] = entry }

        func extract(_ path: String, to target: URL) throws -> Document {
            guard let entry = index[path] else { throw SaveError("Missing save file.") }
            try Data().write(to: target)
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            var written: UInt64 = 0
            let checksum = try zip.extract(entry) { data in
                written += UInt64(data.count)
                try require(written <= entry.uncompressedSize, "The archive is damaged.")
                try output.write(contentsOf: data)
            }
            try require(written == entry.uncompressedSize && checksum == entry.checksum, "The archive is damaged.")
            return try Document(name: baseName(path), url: target)
        }

        let result: JSON
        if slot.image != nil {
            var docs: [Document] = []
            for (number, path) in slot.files.enumerated() {
                docs.append(try extract(path, to: work.appendingPathComponent("slot-\(number)")))
            }
            result = try await prepare(.install, docs, profile: profile, account: "")
        } else {
            let prefix = slot.directory.isEmpty ? "" : slot.directory + "/"
            let part = work.appendingPathComponent("slot-file")
            let relative = { (path: String) in String(path.dropFirst(prefix.count)) }
            let reserved: Set = ["chives.json", "ps5image", "ps5param", "ps5param_size", "ps5key"]
            let files = slot.files.filter { !reserved.contains(relative($0).lowercased()) }
            let total = files.reduce(UInt64(0)) { $0 + (index[$1]?.uncompressedSize ?? 0) }
            let ps4 = titleId?.hasPrefix("CUSA") == true ||
                slot.directory.components(separatedBy: "/").contains { $0.hasPrefix("CUSA") }
            let metadata = try slot.files.first { relative($0).lowercased() == "chives.json" }
                .map { try extract($0, to: part) }
            try await json("/api/create_pfs?size=\(total)" + (ps4 ? "&ps4=1" : ""), upload: metadata)
            for path in files {
                try await json("/api/upload_file?name=\(query(relative(path)))", upload: try extract(path, to: part))
            }
            result = try await json("/api/import_check?uid=\(query(profile.id))")
        }
        let name = result.text("dir_name")
        try require(!result.bool("sfo_zeroed") && matches(result.text("title_id"), "(CUSA|PPSA)[0-9]{5}") &&
                    matches(name, "[a-zA-Z0-9_.-]{1,64}") && name != "." && name != "..",
                    "The console could not verify this slot.")
        if let titleId, !isBlank(titleId) {
            try require(titleId == result.text("title_id"), "The save belongs to a different game.")
        }
        return result
    }
}
