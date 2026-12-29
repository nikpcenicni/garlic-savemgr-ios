import Foundation

public struct Console: Equatable, Sendable {
    public let host: String
    public let label: String
    public init(host: String, label: String) { self.host = host; self.label = label }
}

public struct Profile: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct Save: Equatable, Identifiable, Sendable {
    /// Position in the console's own list. The API addresses saves by this value.
    public let index: Int
    public let title: String
    public let titleId: String
    public let name: String
    public let user: String
    public let platform: String
    public let usb: Bool
    public let backup: Bool

    public var id: Int { index }
    public var source: String { usb ? "USB" : backup ? "Backup" : "Console" }
    /// The save name without the prefix of PS4 images.
    public var slot: String { name.hasPrefix("sdimg_") ? String(name.dropFirst(6)) : name }
    public var fileName: String { "\(titleId)_\(name)" }
}

public struct Entry: Equatable, Sendable {
    public let name: String
    public let size: Int64
}

public struct Library: Sendable {
    public let profiles: [Profile]
    public let saves: [Save]
    public init(profiles: [Profile], saves: [Save]) { self.profiles = profiles; self.saves = saves }
}

/// A local file to send to the console.
public struct Document: Equatable, Sendable {
    public let name: String
    public let size: Int64
    public let url: URL

    public init(name: String, url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber else { throw SaveError("Could not read this file.") }
        self.name = name
        self.size = size.int64Value
        self.url = url
    }
}

public struct OnlineSave: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let titleId: String
    public let detail: String
    public let score: Int
}

public struct OnlineList: Sendable {
    public let connected: Bool
    public let entries: [OnlineSave]
    public let more: Bool
    public let info: String
    public static let disconnected = OnlineList(connected: false, entries: [], more: false, info: "")
}

public enum Tool: String, CaseIterable, Sendable {
    case install = "Import", decrypt = "Decrypt", encrypt = "Encrypt", resign = "Resign"
    public var label: String { rawValue }
}

func baseName(_ path: String) -> String { path.components(separatedBy: "/").last ?? path }

/// Rejects traversal, absolute and empty path components.
public func safePath(_ path: String) -> Bool {
    (1...512).contains(path.utf16.count) && !path.contains("\\") && !path.contains("\0") &&
        path.components(separatedBy: "/").allSatisfy { !["", ".", ".."].contains($0) }
}

public struct SaveError: LocalizedError, Equatable {
    public let message: String
    /// The console did not answer, which is expected while SaveMgr is starting.
    public let unreachable: Bool
    public init(_ message: String, unreachable: Bool = false) {
        self.message = message
        self.unreachable = unreachable
    }
    public var errorDescription: String? { message }
}

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw SaveError(message) }
}

func matches(_ value: String, _ pattern: String) -> Bool {
    value.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
}

/// Percent-encodes everything outside the unreserved set, including "/" and "&".
public func query(_ value: String) -> String {
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
}

public func sizeText(_ bytes: Int64) -> String {
    let value = Double(bytes)
    if bytes >= 1_073_741_824 { return String(format: "%.1f GB", value / 1_073_741_824) }
    if bytes >= 1_048_576 { return String(format: "%.1f MB", value / 1_048_576) }
    if bytes >= 1024 { return String(format: "%.1f KB", value / 1024) }
    return "\(bytes) B"
}
