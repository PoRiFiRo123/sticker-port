import SwiftUI
import UniformTypeIdentifiers

@main
struct StickersApp: App {
    @State private var store = Store()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .task { store.start() }
                // "Open in Stickers" from Files, Google Drive or the share sheet; stickerport://lift?… from the Pi
                .onOpenURL { url in
                    if url.isFileURL { store.importZip(url, scoped: true) } else if url.scheme == "stickerport" { store.handleLink(url) }
                }
        }
    }
}

enum AppTab: String { case packs, settings }

struct RootView: View {
    @Environment(Store.self) private var store
    @State private var tab: AppTab = AppTab(rawValue: Store.arg("-StickersTab") ?? "") ?? .packs
    @State private var picking = false
    @Environment(\.scenePhase) private var phase
    @State private var pendingChain: Task<Void, Never>?
    @AppStorage("stickers.theme") private var theme = "system"
    @AppStorage("stickers.accent") private var accent = "green"

    var body: some View {
        ZStack {
            AmbientBackground()
            TabView(selection: $tab) {
                Tab("Packs", systemImage: "square.stack.fill", value: AppTab.packs) { PacksTab(pick: { picking = true }) }
                Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) { SettingsView(pick: { picking = true; tab = .packs }) }
            }
            .id(accent)
            if let s = store.lift {
                LiftView(session: s).transition(.opacity).zIndex(1)
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.lift == nil)
        .onChange(of: store.selectTab) { _, wanted in
            if let wanted { tab = wanted; store.selectTab = nil }
        }
        // "Add all": back from WhatsApp → the next pack goes over by itself
        .onChange(of: phase) { _, now in
            guard now == .active, store.chain else { return }
            pendingChain?.cancel()
            pendingChain = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled, phase == .active else { return }
                store.continueChain()
            }
        }
        .tint(Theme.on)
        .task {
            // CI screenshots: -StickersLift <n>
            // (reads the launch arguments directly: store.start() may not have run yet)
            if ProcessInfo.processInfo.arguments.contains("-StickersDemo"), Store.arg("-StickersChain") == "YES" { store.chain = true }
            if let n = Store.arg("-StickersLift").flatMap(Int.init) {
                try? await Task.sleep(nanoseconds: 600_000_000)
                store.openLift(at: n)
            }
        }
        .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): store.importZip(url, scoped: true)
            case .failure(let e): store.error = e.localizedDescription
            }
        }
        .overlay(alignment: .top) {
            if let e = store.error {
                Text(e).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassCapsule(tint: .red.opacity(0.3)).padding(.top, 4).padding(.horizontal, 20)
                    .onTapGesture { store.error = nil }
                    .task(id: e) { try? await Task.sleep(nanoseconds: 6_000_000_000); if store.error == e { store.error = nil } }
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if let t = store.toast {
                Label(t, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8).glassCapsule().padding(.top, 4)
                    .onTapGesture { store.toast = nil }
                    .task(id: t) { try? await Task.sleep(nanoseconds: 3_500_000_000); if store.toast == t { store.toast = nil } }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: store.error)
        .animation(.snappy, value: store.toast)
    }
}

/// The Packs tab is the whole flow: a welcome with "Choose zip", the import as it runs, then the packs to send.
struct PacksTab: View {
    @Environment(Store.self) private var store
    var pick: () -> Void
    var body: some View {
        NavigationStack {
            Group {
                if let p = store.importing {
                    ImportingView(progress: p)
                } else if store.packs.isEmpty {
                    WelcomeView(pick: pick)
                } else {
                    LibraryView(pick: pick)
                }
            }
            .background { AmbientBackground() }
            .animation(.smooth, value: store.importing == nil)
            .animation(.smooth, value: store.packs.isEmpty)
        }
    }
}
