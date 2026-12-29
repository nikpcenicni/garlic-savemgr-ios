import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let ink = Color(hex: 0x090c15)
    static let panel = Color(hex: 0x151a29)
    static let line = Color(hex: 0x2a3245)
    static let mint = Color(hex: 0x76e5c6)
    static let accent = Color(hex: 0xada7ff)
    static let onAccent = Color(hex: 0x1b1749)
    static let muted = Color(hex: 0xa9b4cb)
    static let bright = Color(hex: 0xf3f5ff)
    static let danger = Color(hex: 0xffb4ab)
}

struct Heading: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value).font(.title.bold()).foregroundColor(.bright).padding(.vertical, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Caption: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value).font(.subheadline).foregroundColor(.muted).fixedSize(horizontal: false, vertical: true)
    }
}

struct Tile: View {
    let icon: String
    let title: String
    let detail: String
    let action: () -> Void

    init(_ icon: String, _ title: String, _ detail: String, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundColor(.accent).frame(width: 46, height: 46)
                    .background(Color(hex: 0x282b4a), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.semibold).foregroundColor(.bright).lineLimit(2)
                    Text(detail).font(.subheadline).foregroundColor(.muted).lineLimit(3)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundColor(.muted)
            }
            .padding(15)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PrimaryStyle: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.semibold).foregroundColor(.onAccent)
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 50)
            .background(destructive ? Color.danger : .accent, in: RoundedRectangle(cornerRadius: 14))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
    }
}

struct OutlineStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundColor(.accent)
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 50)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0x454d65)))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
    }
}

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.medium)).foregroundColor(selected ? .bright : .muted)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(selected ? Color(hex: 0x292c50) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.clear : .line))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct InputField: View {
    let hint: String
    @Binding var text: String
    var icon: String?
    var submit: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).foregroundColor(.muted) }
            TextField(hint, text: $text, prompt: Text(hint).foregroundColor(.muted))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .foregroundColor(.bright).onSubmit(submit)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundColor(.muted).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 50)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
    }
}

/// Marks the build as an untested alpha wherever the app identifies itself.
struct AlphaLabel: View {
    var body: some View { Text("ALPHA").font(.caption.bold()).foregroundColor(.orange) }
}

/// Scrolling page shared by all screens, limited to a readable width on iPad.
struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) { content }
                .padding(.horizontal, 20).padding(.bottom, 24)
                .frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
