import GarlicCore
import SwiftUI

struct OnlineScreen: View {
    @EnvironmentObject private var model: ManagerModel
    @Environment(\.openURL) private var openURL
    @State private var details: OnlineSave?

    var body: some View {
        Page {
            Heading("Online saves")
            HStack(spacing: 8) {
                Chip(title: "Save DB", selected: model.catalog) { model.showCatalog(true) }
                Chip(title: "My backups", selected: !model.catalog) { model.showCatalog(false) }
            }
            if let list = model.online {
                if list.connected { saves(list) } else { connect }
            } else {
                Button("Load saves") { model.loadOnline() }.buttonStyle(PrimaryStyle())
            }
        }
        .sheet(item: $details) { DescriptionSheet(row: $0) }
    }

    @ViewBuilder private var connect: some View {
        Caption("Connect \(model.profile?.name ?? "") to GarlicSaves to access " +
                (model.catalog ? "the community library." : "your backups."))
        if let code = model.code {
            Text(code).font(.title.bold().monospaced()).foregroundColor(.bright).textSelection(.enabled)
            Button("Approve in browser") {
                if let url = URL(string: "https://garlicsaves.com/device?code=\(query(code))") {
                    openURL(url) { opened in
                        if !opened { model.error = "Open garlicsaves.com/device in a browser and enter the code." }
                    }
                }
            }
            .buttonStyle(PrimaryStyle())
            Button("Check approval") { model.checkLink() }.frame(minHeight: 44)
        } else {
            Button("Connect to GarlicSaves") { model.link() }.buttonStyle(PrimaryStyle())
        }
    }

    @ViewBuilder private func saves(_ list: OnlineList) -> some View {
        if model.catalog {
            InputField(hint: "Game, title ID or description", text: $model.onlineQuery, icon: "magnifyingglass") {
                model.searchOnline()
            }
            .submitLabel(.search)
            HStack {
                Button("Search Save DB") { model.searchOnline() }
                Spacer()
                Caption("Page \(model.page)")
            }
            .frame(minHeight: 44)
        } else { Caption(list.info) }
        if list.entries.isEmpty { Caption("No saves found.") }
        ForEach(list.entries) { row in
            OnlineCard(row: row, catalog: model.catalog, read: { details = row },
                       download: { model.onlineDownload(row) },
                       restore: { model.restore(row) })
        }
        if model.catalog {
            HStack {
                Button("Previous") { model.turnPage(-1) }.disabled(model.page <= 1)
                Spacer()
                Button("Next") { model.turnPage(1) }.disabled(!list.more)
            }
            .frame(minHeight: 44)
        }
        Button("Disconnect GarlicSaves") { model.unlink() }.frame(minHeight: 44)
    }
}

private struct OnlineCard: View {
    let row: OnlineSave
    let catalog: Bool
    let read: () -> Void
    let download: () -> Void
    let restore: (() -> Void)?

    private var canRestore: Bool { catalog || row.title.lowercased().hasSuffix(".zip") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                if catalog {
                    let ps5 = row.titleId.hasPrefix("PPSA")
                    let tint: Color = ps5 ? .mint : .accent
                    Text(ps5 ? "PS5" : "PS4").font(.caption.bold()).foregroundColor(tint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                }
                Text(row.titleId).lineLimit(1)
                Spacer()
                Text(catalog ? "\(row.score) pts" : row.detail).lineLimit(1)
            }
            .font(.footnote).foregroundColor(.muted)
            Button(action: read) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.title).font(.headline).foregroundColor(.bright).lineLimit(2)
                    if catalog {
                        Text(row.styled).font(.subheadline).foregroundColor(.muted).lineLimit(3)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!catalog)
            .accessibilityHint(catalog ? "Read save details" : "")
            Divider().overlay(Color.line)
            HStack(spacing: 10) {
                Button(canRestore ? "Download ZIP" : "Download", action: download).buttonStyle(OutlineStyle())
                if canRestore, let restore {
                    Button(catalog ? "Import" : "Restore", action: restore).buttonStyle(PrimaryStyle())
                }
            }
        }
        .padding(16)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.line))
    }
}

private struct DescriptionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let row: OnlineSave

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(row.title).font(.title2.bold()).foregroundColor(.bright)
                    Caption(row.titleId)
                    Text(row.styled).foregroundColor(.bright).textSelection(.enabled)
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.panel.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

private extension OnlineSave {
    /// Inline Markdown only, with links left inert.
    var styled: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let source = detail.isEmpty ? "No description provided." : detail
        var text = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
        text.link = nil
        return text
    }
}
