import Foundation
import Markdown

/// Markdown flattened to styled text. Remote images and HTML are never loaded.
public struct Description: Equatable, Sendable {
    public struct Style: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Style(rawValue: 1)
        public static let italic = Style(rawValue: 2)
        public static let strike = Style(rawValue: 4)
        public static let code = Style(rawValue: 8)
        public static let link = Style(rawValue: 16)
    }
    public struct Run: Equatable, Sendable {
        public let text: String
        public let style: Style
    }
    public internal(set) var runs: [Run] = []
    public internal(set) var links: [String] = []
    public var text: String { runs.map(\.text).joined() }
}

public func formatDescription(_ source: String, preview: Bool) -> Description {
    if source.utf16.count > 32000 { return Description(runs: [.init(text: source, style: [])]) }
    var renderer = Renderer(preview: preview)
    renderer.render(Markdown.Document(parsing: source, options: [.disableSmartOpts]), [], 0)
    return renderer.result
}

private struct Renderer {
    let preview: Bool
    var result = Description()

    private var lineBreak: String { preview ? " " : "\n" }

    private mutating func append(_ text: String, _ style: Description.Style) {
        if !text.isEmpty { result.runs.append(.init(text: text, style: style)) }
    }

    private mutating func line() {
        if !result.runs.isEmpty { append(lineBreak, []) }
    }

    private mutating func children(_ node: Markup, _ style: Description.Style, _ depth: Int) {
        for child in node.children { render(child, style, depth + 1) }
    }

    private func trimEnd(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
    }

    mutating func render(_ node: Markup, _ style: Description.Style, _ depth: Int) {
        if depth > 64 { return }
        switch node {
        case let node as Markdown.Text: append(node.string, style)
        case is SoftBreak, is LineBreak: append(lineBreak, style)
        case is Paragraph:
            // The first paragraph continues the line its bullet or quote mark started.
            let nested = node.parent is ListItem || node.parent is BlockQuote
            if !nested || node.indexInParent != 0 { line() }
            children(node, style, depth)
        case is Heading: line(); children(node, style.union(.bold), depth)
        case is Strong: children(node, style.union(.bold), depth)
        case is Emphasis: children(node, style.union(.italic), depth)
        case is Strikethrough: children(node, style.union(.strike), depth)
        case let node as InlineCode: append(node.code, style.union(.code))
        case let node as CodeBlock: line(); append(trimEnd(node.code), style.union(.code))
        case is BlockQuote:
            line()
            append("❯ ", style)
            children(node, style.union(.italic), depth)
        case let node as ListItem:
            line()
            if let list = node.parent as? OrderedList {
                append("\(Int(list.startIndex) + node.indexInParent). ", style)
            } else { append("• ", style) }
            if let box = node.checkbox { append(box == .checked ? "☑ " : "☐ ", style) }
            children(node, style, depth)
        case let node as Markdown.Link:
            if let target = node.destination, let url = URL(string: target),
               ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false, url.user == nil {
                if !result.links.contains(target) { result.links.append(target) }
                children(node, style.union(.link), depth)
            } else { children(node, style, depth) }
        case let node as InlineHTML: append(node.rawHTML, style)
        case let node as HTMLBlock: line(); append(trimEnd(node.rawHTML), style)
        case is ThematicBreak: line(); append("―", style)
        case is Table.Head, is Table.Row: line(); children(node, style, depth)
        case is Table.Cell:
            if node.indexInParent > 0 { append(" | ", style) }
            children(node, style, depth)
        default: children(node, style, depth)
        }
    }
}
