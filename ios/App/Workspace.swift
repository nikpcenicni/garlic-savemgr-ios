import Foundation

/// Temporary storage for picked files, downloads and archives. Emptied on launch.
enum Workspace {
    private static let root = FileManager.default.temporaryDirectory.appendingPathComponent("workspace", isDirectory: true)

    static func reset() { try? FileManager.default.removeItem(at: root) }

    /// Every item gets its own folder so names can repeat.
    static func folder() throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func file(named name: String) throws -> URL {
        var safe = name.map { "/:\\\0".contains($0) ? "_" : $0 }.reduce(into: "") { $0.append($1) }
        while safe.utf8.count > 200 { safe.removeFirst() }
        if safe.isEmpty || safe == "." || safe == ".." { safe = "save" }
        return try folder().appendingPathComponent(safe)
    }

    static func adopt(_ picked: URL) throws -> URL {
        let target = try folder().appendingPathComponent(picked.lastPathComponent)
        try FileManager.default.moveItem(at: picked, to: target)
        return target
    }

    static func discard(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}
