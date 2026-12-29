import Foundation

/// Small typed view over a JSON object returned by SaveMgr.
public struct JSON {
    private let values: [String: Any]

    public init(_ data: Data) throws {
        guard let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SaveError("Unexpected response from SaveMgr.")
        }
        self.values = values
    }

    private init(values: [String: Any]) { self.values = values }

    public func has(_ key: String) -> Bool { values[key] != nil }

    public func text(_ key: String) -> String {
        if let value = values[key] as? String { return value }
        return (values[key] as? NSNumber)?.stringValue ?? ""
    }

    public func string(_ key: String) throws -> String {
        guard values[key] is String || values[key] is NSNumber else {
            throw SaveError("SaveMgr response is missing \(key).")
        }
        return text(key)
    }

    public func bool(_ key: String, default fallback: Bool = false) -> Bool {
        (values[key] as? NSNumber)?.boolValue ?? fallback
    }

    public func int(_ key: String) -> Int64 { (values[key] as? NSNumber)?.int64Value ?? 0 }

    public func objects(_ key: String) throws -> [JSON] {
        guard let list = values[key] as? [[String: Any]] else {
            throw SaveError("SaveMgr response is missing \(key).")
        }
        return list.map(JSON.init(values:))
    }

    public func ints(_ key: String) throws -> [Int] {
        guard let list = values[key] as? [NSNumber] else {
            throw SaveError("SaveMgr response is missing \(key).")
        }
        return list.map(\.intValue)
    }

    @discardableResult
    public func check() throws -> JSON {
        let message = text("error")
        if !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SaveError(String(message.prefix(200)))
        }
        if has("ok") && !bool("ok") { throw SaveError("SaveMgr could not complete the request.") }
        return self
    }
}

func isBlank(_ value: String) -> Bool {
    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

func library(users: JSON, saves: JSON) throws -> Library {
    let profiles = try users.objects("users").map { user in
        let name = user.text("name")
        return Profile(id: try user.string("id"), name: isBlank(name) ? "PS5 profile" : name)
    }
    try require(!profiles.isEmpty, "No profiles found on this PS5.")
    let list = try saves.objects("saves").enumerated().map { index, save in
        let id = try save.string("title_id")
        let title = save.text("title_name")
        return Save(index: index, title: isBlank(title) ? id : title, titleId: id,
                    name: try save.string("save_name"), user: try save.string("uid"),
                    platform: try save.string("type").uppercased(),
                    usb: save.bool("usb"), backup: save.bool("backup"))
    }
    return Library(profiles: profiles, saves: list)
}
