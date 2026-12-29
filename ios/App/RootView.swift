import GarlicCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: ManagerModel

    var body: some View {
        ZStack {
            Color.ink.ignoresSafeArea()
            Group {
                if model.console == nil { DiscoveryScreen() } else { ConnectedView() }
            }
            .accessibilityHidden(DialogLayer.isVisible(model))
            DialogLayer()
        }
        .overlay(alignment: .bottom) {
            NoticeView().sheet(item: $model.export) { file in
                ExportView(file: file) { model.exported(file.url, completed: $0) }.ignoresSafeArea()
                    .onDisappear { model.exported(file.url, completed: false) }
            }
        }
        .sheet(item: $model.picker) { request in
            DocumentPicker(request: request).ignoresSafeArea()
        }
    }
}

private struct ConnectedView: View {
    @EnvironmentObject private var model: ManagerModel

    var body: some View {
        VStack(spacing: 0) {
            Header()
            ZStack {
                // Keeps the library's scroll position while a save is open.
                TabView(selection: Binding(get: { model.tab }, set: { model.show($0) })) {
                    page("Library", "list.bullet", .library) { LibraryScreen() }
                    page("Tools", "wrench.and.screwdriver", .tools) { ToolsScreen() }
                    page("Online", "square.and.arrow.up", .online) { OnlineScreen() }
                    page("Settings", "gearshape", .settings) { SettingsScreen() }
                }
                .accessibilityHidden(model.selected != nil || model.tool != nil)
                if let save = model.selected {
                    DetailsScreen(save: save).background(Color.ink.ignoresSafeArea())
                } else if let tool = model.tool {
                    ToolScreen(tool: tool).background(Color.ink.ignoresSafeArea())
                }
            }
        }
    }

    private func page<Content: View>(_ title: String, _ icon: String, _ tab: ManagerTab,
                                     @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.ink.ignoresSafeArea())
            .toolbarBackground(Color.panel, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .tabItem { Label(title, systemImage: icon) }
            .tag(tab)
    }
}

private struct Header: View {
    @EnvironmentObject private var model: ManagerModel

    var body: some View {
        HStack(spacing: 8) {
            Image("Garlic").resizable().frame(width: 36, height: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.console?.label ?? "").font(.headline).foregroundColor(.bright).lineLimit(1)
                HStack(spacing: 6) {
                    Text("Connected").foregroundColor(.mint)
                    AlphaLabel()
                }
                .font(.caption)
            }
            Spacer(minLength: 8)
            Menu {
                ForEach(model.library.profiles) { person in
                    Button { model.select(person) } label: {
                        if person.id == model.profile?.id { Label(person.name, systemImage: "checkmark") } else { Text(person.name) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(model.profile?.name ?? "").lineLimit(1).frame(maxWidth: 140, alignment: .trailing)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
            }
            .accessibilityLabel("Profile: \(model.profile?.name ?? "")")
            .disabled(model.selected != nil || model.tool != nil)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }
}

private struct NoticeView: View {
    @EnvironmentObject private var model: ManagerModel

    var body: some View {
        if let notice = model.notice {
            Text(notice).font(.subheadline).foregroundColor(.ink).padding(14)
                .frame(maxWidth: 520, alignment: .leading)
                .background(Color.bright, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 20).padding(.bottom, 64)
                .onTapGesture { model.notice = nil }
                .task(id: notice) {
                    UIAccessibility.post(notification: .announcement, argument: notice)
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if !Task.isCancelled { model.notice = nil }
                }
        }
    }
}

/// All dialogs share one layer. System alerts cannot be swapped for one another
/// while a transfer moves from progress to an error or a confirmation.
private struct DialogLayer: View {
    @EnvironmentObject private var model: ManagerModel

    static func isVisible(_ model: ManagerModel) -> Bool {
        if model.confirmation != nil { return true }
        if model.usb != nil { return true }
        if model.importing { return true }
        if model.slots != nil { return true }
        return !model.busy.isEmpty || model.error != nil
    }

    var body: some View {
        if Self.isVisible(model) {
            ZStack {
                Color.black.opacity(0.6).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 16) { content }
                    .padding(22).frame(maxWidth: 420)
                    .background(Color.panel, in: RoundedRectangle(cornerRadius: 24))
                    .padding(24)
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }

    @ViewBuilder private var content: some View {
        if !model.busy.isEmpty {
            busy
        } else if let message = model.error {
            title("SaveMgr")
            Caption(message)
            Button("Close") { model.error = nil }.buttonStyle(PrimaryStyle())
        } else if let question = model.confirmation {
            title(question.title)
            Caption(question.message)
            HStack(spacing: 10) {
                Button("Cancel") { model.cancelConfirmation() }.buttonStyle(OutlineStyle())
                Button("Confirm") { model.confirm() }.buttonStyle(PrimaryStyle(destructive: question.destructive))
            }
        } else if let slots = model.slots {
            title("Select a save slot")
            choices(slots.map(\.label)) { model.selectSlot(slots[$0]) }
            Button("Cancel") { model.discardArchive() }.buttonStyle(OutlineStyle())
        } else if let drives = model.usb {
            title("Choose USB drive")
            choices(drives.map { "USB \($0)" }) { model.dumpUsb(drives[$0]) }
            Button("Cancel") { model.usb = nil }.buttonStyle(OutlineStyle())
        } else {
            title("Finish the pending import")
            Caption("Close the staged save on the PS5 before continuing.")
            Button("Close save") { model.cancelImport() }.buttonStyle(PrimaryStyle())
        }
    }

    private func title(_ value: String) -> some View {
        Text(value).font(.title3.bold()).foregroundColor(.bright).accessibilityAddTraits(.isHeader)
    }

    private func choices(_ names: [String], action: @escaping (Int) -> Void) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(names.indices, id: \.self) { index in
                    Button { action(index) } label: {
                        Text(names[index]).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(Rectangle())
                    }
                }
            }
        }
        .frame(maxHeight: min(CGFloat(names.count) * 60, 320))
    }

    @ViewBuilder private var busy: some View {
        title(model.busy)
        if model.waitingForManager {
            Caption("Start SaveMgr on your PS5. Your library will open automatically once it responds.")
        }
        if let progress = model.progress, progress.size > 0 {
            ProgressView(value: min(1, Double(progress.count) / Double(progress.size)))
            Caption("\(sizeText(progress.count)) / \(sizeText(progress.size))")
        } else {
            HStack(spacing: 12) {
                ProgressView()
                if let progress = model.progress { Caption(sizeText(progress.count)) }
            }
        }
        if model.waitingForManager {
            Button("Cancel") { model.cancelConnection() }.buttonStyle(OutlineStyle())
        }
    }
}
