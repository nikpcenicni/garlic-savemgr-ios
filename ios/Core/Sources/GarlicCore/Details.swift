import Foundation

/// What a save says about itself, to tell the slots of one game apart.
public struct SaveDetails: Equatable, Sendable {
    /// Title, subtitle and description, without blanks and repeats.
    public let lines: [String]
    public let picture: Data?
}

/// Reads the text values of a param.sfo file. Damaged entries are skipped.
func sfoTexts(_ data: Data) -> [String: String] {
    let bytes = [UInt8](data)
    func number(_ offset: Int, _ size: Int) -> Int {
        (0..<size).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
    }
    func text(_ start: Int, _ limit: Int) -> String? {
        guard start < bytes.count else { return nil }
        let end = min(bytes.count, start + limit)
        return String(bytes: bytes[start..<end].prefix { $0 != 0 }, encoding: .utf8)
    }
    guard bytes.count >= 20, bytes[0..<4] == [0, 0x50, 0x53, 0x46] else { return [:] }
    let keys = number(8, 4), values = number(12, 4)
    var result: [String: String] = [:]
    for index in 0..<min(number(16, 4), (bytes.count - 20) / 16) {
        let entry = 20 + index * 16
        // 0x0204 marks text. Other formats hold numbers or raw bytes.
        guard number(entry + 2, 2) == 0x0204, let key = text(keys + number(entry, 2), 64),
              let value = text(values + number(entry + 12, 4), number(entry + 4, 4)) else { continue }
        result[key] = value
    }
    return result
}

extension SaveMgr {
    /// Describes the mounted save. Only reads, and never fails: a save opens without its details too.
    public func details(_ files: [Entry]) async -> SaveDetails {
        func read(_ name: String, _ path: String) async -> Data? {
            guard files.contains(where: { $0.name == name && $0.size > 0 }) else { return nil }
            return try? await contents(path)
        }
        let sfo = await read("sce_sys/param.sfo", "/api/download_file?name=\(query("sce_sys/param.sfo"))")
        let texts = sfo.map(sfoTexts) ?? [:]
        var lines: [String] = []
        for key in ["MAINTITLE", "SUBTITLE", "DETAIL"] {
            let line = (texts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty && !lines.contains(line) { lines.append(line) }
        }
        return SaveDetails(lines: lines, picture: await read("sce_sys/icon0.png", "/api/icon"))
    }
}
