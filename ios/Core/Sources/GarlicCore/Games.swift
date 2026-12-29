/// All saves of one game, in library order.
public struct Game: Equatable, Identifiable, Sendable {
    public let title: String
    public let saves: [Save]
    public var id: String { saves[0].titleId }
}

/// Groups saves by title ID. Console saves come before backups and USB copies.
public func games(_ saves: [Save]) -> [Game] {
    func rank(_ save: Save) -> Int { save.usb ? 2 : save.backup ? 1 : 0 }
    return Dictionary(grouping: saves, by: \.titleId).values
        .map { list in
            let sorted = list.sorted { (rank($0), $0.index) < (rank($1), $1.index) }
            return Game(title: sorted[0].title, saves: sorted)
        }
        .sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
}
