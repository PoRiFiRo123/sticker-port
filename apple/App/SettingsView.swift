import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    var pick: () -> Void
    @AppStorage("stickers.theme") private var theme = "system"
    @AppStorage("stickers.accent") private var accent = "green"
    @State private var confirmReset = false
    @State private var confirmUnsent = false

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                if store.demo {
                    Section { Text("Demo mode: made-up stickers. Nothing is sent to WhatsApp.").font(.footnote).foregroundStyle(Theme.text2) }
                }
                Section("Appearance") {
                    Picker(selection: $theme) {
                        Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                    } label: { SettingsLabel(title: "Theme", symbol: "circle.lefthalf.filled", color: Color(hex: "#5856D6")) }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SettingsLabel(title: "Accent", symbol: "paintpalette.fill", color: Color(hex: "#FF2D55"))
                            Spacer()
                            Text(Accent.name).foregroundStyle(Theme.text2)
                        }
                        HStack(spacing: 10) {
                            ForEach(Accent.presets, id: \.key) { p in
                                Button { accent = p.key } label: {
                                    Circle().fill(Color(hex: p.hex)).frame(width: 28, height: 28)
                                        .overlay(Circle().strokeBorder(Color.primary, lineWidth: accent == p.key ? 2 : 0).padding(-4))
                                }.buttonStyle(.plain).accessibilityLabel(p.name)
                            }
                        }
                        .padding(.leading, 4)
                    }.padding(.vertical, 4)
                }
                Section {
                    LabeledContent { TextField("My Stickers", text: $store.prefix).multilineTextAlignment(.trailing) } label: {
                        SettingsLabel(title: "Pack name", symbol: "textformat", color: Color(hex: "#0A84FF"))
                    }
                    LabeledContent { TextField("Your name", text: $store.publisher).multilineTextAlignment(.trailing) } label: {
                        SettingsLabel(title: "Made by", symbol: "person.fill", color: Color(hex: "#FF9F0A"))
                    }
                    LabeledContent { TextField("🙂", text: $store.emoji).multilineTextAlignment(.trailing).frame(maxWidth: 60) } label: {
                        SettingsLabel(title: "Emoji", symbol: "face.smiling", color: Color(hex: "#FFCC00"))
                    }
                } header: { Text("In WhatsApp") } footer: {
                    Text("Shown in WhatsApp's sticker tray as \"\(store.prefix) 1\", \"\(store.prefix) Animated 1\"… WhatsApp asks for an emoji on every sticker; it only affects suggestions. Changes apply to packs you add after this.")
                }
                Section {
                    LabeledContent("Stickers", value: store.library.stickerCount.formatted())
                    LabeledContent("Packs", value: "\(store.library.sentCount) of \(store.packs.count) added")
                    LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: Int64(store.diskBytes), countStyle: .file))
                    Button(action: pick) { SettingsLabel(title: "Add another zip", symbol: "doc.zipper", color: Color(hex: "#30D158")) }
                    Button { confirmUnsent = true } label: { SettingsLabel(title: "Mark all as not added", symbol: "arrow.uturn.backward", color: Color(hex: "#8E8E93")) }
                        .disabled(store.packs.isEmpty)
                    Button(role: .destructive) { confirmReset = true } label: { SettingsLabel(title: "Delete everything", symbol: "trash.fill", color: .red) }
                        .disabled(store.packs.isEmpty)
                } header: { Text("Library") } footer: {
                    Text("Use Mark all as not added if you reinstalled WhatsApp. Deleting here never removes packs from WhatsApp.")
                }
                Section {
                    HelpRow(title: "Favourites", text: "Apps can't add favourites for you. In WhatsApp, send a sticker (or find one in a chat), tap it › Add to Favourites.")
                    HelpRow(title: "New stickers", text: "Tap a sticker someone sent you › Add to Favourites, or use + › Create in WhatsApp's sticker tray.")
                    HelpRow(title: "When you're done", text: "WhatsApp keeps its own copy of every pack, so you can delete this app and free the slot.")
                } header: { Text("Good to know") }
                Section {
                    LabeledContent("App", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
                    Link("Builds on GitHub", destination: URL(string: "https://github.com/PoRiFiRo123/sticker-port/releases")!)
                } footer: { Text("Sticker Port · moves Android WhatsApp stickers to iPhone") }
            }
            .scrollContentBackground(.hidden)
            .background { AmbientBackground() }
            .navigationTitle("Settings")
            .confirmationDialog("Delete all stickers from this app?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) { store.reset() }
            } message: { Text("Packs you've already added stay in WhatsApp.") }
            .confirmationDialog("Mark every pack as not added?", isPresented: $confirmUnsent, titleVisibility: .visible) {
                Button("Mark all as not added") { store.markAllUnsent() }
            }
        }
    }
}

private struct HelpRow: View {
    var title: String
    var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.footnote).foregroundStyle(Theme.text2)
        }
        .padding(.vertical, 2)
    }
}
