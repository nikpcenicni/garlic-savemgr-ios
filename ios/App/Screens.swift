import GarlicCore
import SwiftUI

struct DiscoveryScreen: View {
    @EnvironmentObject private var model: ManagerModel
    @State private var manual = false
    @State private var address = ""

    private var host: String { address.trimmingCharacters(in: .whitespaces) }
    // Broadcast search is unavailable in most sideloaded builds, so offer the address right away.
    private var showAddress: Bool { manual || !model.searching && model.consoles.isEmpty }

    var body: some View {
        Page {
            HStack {
                Image("Garlic").resizable().frame(width: 38, height: 38).accessibilityHidden(true)
                Text("GarlicSaveMgr").font(.title3.bold()).foregroundColor(.bright)
                AlphaLabel()
            }
            .padding(.top, 20)
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "wifi").font(.title).foregroundColor(.mint).accessibilityHidden(true)
                Heading("Choose your PS5")
                Caption("Start SaveMgr on your console. Keep your device and PS5 on the same trusted Wi-Fi network.")
                if model.searching {
                    HStack(spacing: 10) { ProgressView().tint(.mint); Caption("Looking for consoles…") }
                }
            }
            .padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(hex: 0x2b2855), Color(hex: 0x171f36)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 26))
            ForEach(model.consoles, id: \.host) { console in
                Tile("play.fill", console.label, console.host) { model.connect(console) }
            }
            if !model.lastHost.isEmpty, !model.consoles.contains(where: { $0.host == model.lastHost }) {
                Tile("clock", "Last connected", model.lastHost) {
                    model.connect(Console(host: model.lastHost, label: "PS5"))
                }
            }
            if !model.searching && model.consoles.isEmpty {
                Caption("No PS5 found automatically. Enter the address from Settings → Network → Connection Status on your PS5.")
            }
            HStack {
                Button("Scan again") { model.discover() }.disabled(model.searching)
                Spacer()
                if model.searching || !model.consoles.isEmpty {
                    Button(manual ? "Hide address" : "Enter IP address") { manual.toggle() }
                }
            }
            .frame(minHeight: 44)
            if showAddress {
                InputField(hint: "PS5 local IP address", text: $address, submit: connect)
                    .keyboardType(.numbersAndPunctuation).submitLabel(.go)
                Button("Connect", action: connect).buttonStyle(PrimaryStyle()).disabled(!privateAddress(host))
            }
            Caption("Untested alpha. Keep a separate copy of important saves.")
        }
        .onAppear { if address.isEmpty { address = model.lastHost } }
    }

    private func connect() {
        if privateAddress(host) { model.connect(Console(host: host, label: "PS5")) }
    }
}

struct LibraryScreen: View {
    @EnvironmentObject private var model: ManagerModel

    private var saves: [Save] {
        model.library.saves.filter { save in
            save.user == model.profile?.id && (model.platform == "All" || save.platform == model.platform) &&
                (model.source == "All" || save.source == model.source) &&
                (model.search.isEmpty || [save.title, save.titleId, save.name].contains {
                    $0.range(of: model.search, options: .caseInsensitive) != nil
                })
        }
    }

    var body: some View {
        let saves = self.saves
        Page {
            HStack {
                Heading("My saves")
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }
                    .accessibilityLabel("Refresh saves")
            }
            InputField(hint: "Game, title ID or slot", text: $model.search, icon: "magnifyingglass")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["All", "PS5", "PS4"], id: \.self) { option in
                        Chip(title: option, selected: model.platform == option) { model.platform = option }
                    }
                    ForEach(["Console", "USB", "Backup"], id: \.self) { option in
                        Chip(title: option, selected: model.source == option) {
                            model.source = model.source == option ? "All" : option
                        }
                    }
                }
                .padding(1)
            }
            Caption(saves.count == 1 ? "1 save" : "\(saves.count) saves")
            if saves.isEmpty { Caption("No saves match this profile and filter.") }
            ForEach(games(saves)) { GameCard(game: $0) }
        }
        .refreshable { await model.refresh()?.value }
    }
}

/// One game with a row for each of its saves.
private struct GameCard: View {
    @EnvironmentObject private var model: ManagerModel
    let game: Game

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(game.title).font(.headline).foregroundColor(.bright).accessibilityAddTraits(.isHeader)
                Text("\(game.id) · \(game.saves.count == 1 ? "1 save" : "\(game.saves.count) saves")")
                    .font(.footnote).foregroundColor(.muted)
            }
            .padding(15)
            ForEach(game.saves) { save in
                Divider().overlay(Color.line)
                Button { model.open(save) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(save.slot).foregroundColor(.accent)
                            Text("\(save.platform) · \(save.source)").font(.subheadline).foregroundColor(.muted)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundColor(.muted)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// The open save's own picture and text, which can tell similar slots apart.
private struct SaveSummary: View {
    let details: SaveDetails

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let picture = details.picture.flatMap(UIImage.init(data:)) {
                Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Save picture")
            }
            ForEach(details.lines, id: \.self) { line in
                Text(line).font(line == details.lines.first ? .headline : .subheadline)
                    .foregroundColor(line == details.lines.first ? .bright : .muted)
            }
            if details.lines.isEmpty && details.picture == nil {
                Caption("No title or picture available for this save.")
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct DetailsScreen: View {
    @EnvironmentObject private var model: ManagerModel
    let save: Save

    var body: some View {
        Page {
            Button {
                if model.mounted { model.finishMount() } else { model.selected = nil }
            } label: { Label(model.mounted ? "Close save" : "Library", systemImage: "chevron.left").frame(minHeight: 44) }
            Heading(save.title)
            Caption("\(save.titleId) · \(save.platform) · \(save.source)")
            Text(save.name).foregroundColor(.accent)
            if model.mounted { mounted } else { actions }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Browse files") { model.mount() }.buttonStyle(PrimaryStyle())
        if save.usb { Button("Import to PS5") { model.importUsb(save) }.buttonStyle(PrimaryStyle()) }
        Tile("arrow.down.doc", "Download encrypted", "Original save image") {
            model.downloadRaw(save)
        }
        if !save.usb && !save.backup {
            Tile("icloud.and.arrow.up", "Back up to cloud", "Use the destination configured on your PS5") { model.backup() }
        }
        Tile("externaldrive", "Copy to USB", "Choose a drive connected to the console") { model.usbList() }
        Tile("square.stack", "Export game", "All save slots for this title") {
            model.download("\(save.titleId)_saves.zip", "/api/export_title?id=\(query(save.titleId))&uid=\(query(save.user))")
        }
        Tile("square.stack.3d.up", "Export decrypted game", "All slots as a ZIP") {
            model.download("\(save.titleId)_decrypted.zip", "/api/export_title_dec?id=\(query(save.titleId))&uid=\(query(save.user))")
        }
        Button("Delete save") { model.delete(save) }.foregroundColor(.danger).frame(minHeight: 44)
    }

    @ViewBuilder private var mounted: some View {
        if let details = model.details { SaveSummary(details: details) }
        Button("Download decrypted ZIP") { model.download(save.fileName + ".zip", "/api/download") }.buttonStyle(PrimaryStyle())
        Button("Add file") { model.addFile() }.frame(minHeight: 44)
        ForEach(model.files, id: \.name) { file in
            VStack(alignment: .leading, spacing: 0) {
                Tile("pencil", file.name, "\(sizeText(file.size)) · Tap to replace") { model.replace(file) }
                HStack(spacing: 24) {
                    Button("Download file") {
                        model.download(file.name.components(separatedBy: "/").last ?? file.name,
                                       "/api/download_file?name=\(query(file.name))", zip: false)
                    }
                    Button("Delete") { model.delete(file) }.foregroundColor(.danger)
                }
                .font(.subheadline).frame(minHeight: 44).padding(.leading, 15)
            }
        }
    }
}

struct ToolsScreen: View {
    @EnvironmentObject private var model: ManagerModel

    var body: some View {
        Page {
            Heading("Save tools")
            Tile("plus", "Import", "Install a save on \(model.profile?.name ?? "")") { model.openTool(.install) }
            Tile("lock.open", "Decrypt", "Export a save as a ZIP") { model.openTool(.decrypt) }
            Tile("lock", "Encrypt", "Create a save from a decrypted ZIP") { model.openTool(.encrypt) }
            Tile("person", "Resign", "Change the account ID on a save") { model.openTool(.resign) }
        }
    }
}

struct ToolScreen: View {
    @EnvironmentObject private var model: ManagerModel
    let tool: Tool

    var body: some View {
        Page {
            Button { model.closeTool() } label: { Label("Tools", systemImage: "chevron.left").frame(minHeight: 44) }
            Heading(tool.label)
            Caption(tool == .encrypt ? "Choose one decrypted ZIP."
                    : "Choose a PS5 save image. For PS4, select the image and matching .bin file together.")
            if tool == .install {
                Caption("Destination: \(model.profile?.name ?? "")")
                Button("Choose a ZIP archive") { model.chooseArchive() }.buttonStyle(PrimaryStyle())
            }
            if tool == .resign || tool == .encrypt {
                InputField(hint: tool == .encrypt ? "Account ID (optional)" : "Account ID", text: Binding(
                    get: { model.account },
                    set: { model.account = String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(16)) }
                )).keyboardType(.asciiCapable)
                Button("Use active PS5 account") { model.useCurrentAccount() }.frame(minHeight: 44)
            }
            Button(model.chosen.isEmpty ? "Choose files" : "Choose different files") { model.chooseFiles() }
                .buttonStyle(OutlineStyle())
            ForEach(model.chosen, id: \.url) { Caption($0.name) }
            Button(tool.label) { model.runTool() }.buttonStyle(PrimaryStyle())
                .disabled(model.chosen.isEmpty || tool == .resign && model.account.count != 16)
        }
    }
}

struct SettingsScreen: View {
    @EnvironmentObject private var model: ManagerModel

    var body: some View {
        Page {
            Heading("Settings")
            Caption("Console")
            Text(model.console?.label ?? "").font(.title3.bold()).foregroundColor(.bright)
            Caption("\(model.console?.host ?? "") · Port 8082")
            Caption("SaveMgr uses local HTTP. Only connect on a trusted network.")
            Button("Change console") { model.disconnect() }.buttonStyle(PrimaryStyle())
            Button("Refresh library") { model.refresh() }.buttonStyle(OutlineStyle())
            Caption("GarlicSaveMgr \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") alpha")
        }
    }
}
