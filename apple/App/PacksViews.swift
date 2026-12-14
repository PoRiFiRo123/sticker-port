import SwiftUI

// MARK: - Welcome

struct WelcomeView: View {
    var pick: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "face.smiling.inverse")
                        .font(.system(size: 30, weight: .semibold)).foregroundStyle(Accent.onAccent)
                        .frame(width: 58, height: 58).background(Theme.on, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text("Bring your WhatsApp stickers over").font(.system(size: 26, weight: .bold))
                    Text("Pick the zip with your Android stickers. The app checks every one, drops copies, fixes the ones WhatsApp would refuse and packs them 30 at a time.")
                        .font(.subheadline).foregroundStyle(Theme.text2)
                }
                .card(20)

                VStack(alignment: .leading, spacing: 0) {
                    Step(n: 1, title: "Choose the zip", text: "From Google Drive or Files. It can be big; nothing leaves your phone.")
                    Divider().padding(.leading, 52)
                    Step(n: 2, title: "Let it work", text: "Thousands of stickers take a minute or two. Keep the app open.")
                    Divider().padding(.leading, 52)
                    Step(n: 3, title: "Add each pack", text: "Tap Add to WhatsApp, tap Add in WhatsApp, come back for the next one.")
                }
                .card(4)

                Label("Or in Google Drive: tap ⋯ on the zip › Open in › Stickers.", systemImage: "lightbulb")
                    .font(.footnote).foregroundStyle(Theme.text2).padding(.horizontal, 6)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Stickers")
        .safeAreaInset(edge: .bottom) {
            Button(action: pick) {
                Label("Choose zip", systemImage: "doc.zipper").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .glassButton(prominent: true).controlSize(.large)
            .padding(.horizontal, 20).padding(.bottom, 8)
        }
    }
}

private struct Step: View {
    var n: Int
    var title: String
    var text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.on)
                .frame(width: 28, height: 28).background(Theme.on.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(Theme.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }
}

// MARK: - Importing

struct ImportingView: View {
    @Environment(Store.self) private var store
    var progress: ImportProgress
    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            ZStack {
                Circle().stroke(Theme.fill, lineWidth: 14)
                Circle().trim(from: 0, to: progress.fraction).stroke(Theme.on, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90)).animation(.smooth, value: progress.fraction)
                VStack(spacing: 2) {
                    Text("\(Int(progress.fraction * 100))%").font(.system(size: 40, weight: .bold).monospacedDigit())
                    Text(progress.total > 0 ? "\(progress.done.formatted()) of \(progress.total.formatted())" : " ")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.text2)
                }
            }
            .frame(width: 210, height: 210)
            Text(progress.phase).font(.headline)
            HStack(spacing: 10) {
                Count(value: progress.added, label: "Added", color: Theme.on)
                Count(value: progress.duplicates, label: "Copies", color: .secondary)
                Count(value: progress.fixed, label: "Fixed", color: .orange)
                Count(value: progress.skipped, label: "Skipped", color: .red)
            }
            .padding(.horizontal, 16)
            Text("Keep the app open until this finishes. The screen stays on.").font(.footnote).foregroundStyle(Theme.text2)
            Spacer()
            Button("Cancel", role: .cancel) { store.cancelImport() }.glassButton().padding(.bottom, 12)
        }
        .navigationTitle("Importing")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct Count: View {
    var value: Int
    var label: String
    var color: Color
    var body: some View {
        VStack(spacing: 2) {
            Text(value.formatted()).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(color).contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(Theme.text2)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Library

struct LibraryView: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var phase
    var pick: () -> Void
    @State private var showReport = false
    @State private var showLiftHelp = false
    @State private var open: Pack?
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        let packs = store.packs
        let sent = store.library.sentCount
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary(packs: packs.count, sent: sent)
                if let r = store.lastReport, !r.skipped.isEmpty || r.fixed + r.madeStill > 0 {
                    Button { showReport = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: r.skipped.isEmpty ? "wand.and.stars" : "exclamationmark.triangle.fill")
                                .foregroundStyle(r.skipped.isEmpty ? Theme.on : .orange)
                            Text(reportLine(r)).font(.subheadline).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.text3)
                        }
                        .card(14)
                    }.buttonStyle(.plain)
                }
                LiftCard(help: { showLiftHelp = true })
                Text("Packs").font(.title3.weight(.bold)).padding(.top, 4)
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(packs) { p in
                        Button { open = p } label: { PackCard(pack: p) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 130)
        }
        .navigationTitle("Stickers")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(action: pick) { Label("Add another zip", systemImage: "doc.zipper") }
                    if !store.library.reports.isEmpty { Button { showReport = true } label: { Label("Import report", systemImage: "list.bullet.clipboard") } }
                } label: { Image(systemName: "plus") }
            }
        }
        .navigationDestination(item: $open) { PackDetailView(packID: $0.id) }
        .sheet(isPresented: $showReport) { ReportView() }
        .sheet(isPresented: $showLiftHelp) { LiftHelpView() }
        .task {
            // CI screenshots: -StickersOpenPack <n> / -StickersReport YES
            if store.demo, let n = Store.arg("-StickersOpenPack").flatMap(Int.init), n < packs.count { open = packs[n] }
            if store.demo, Store.arg("-StickersReport") == "YES" { showReport = true }
            if store.demo, Store.arg("-StickersLiftHelp") == "YES" { showLiftHelp = true }
        }
        .safeAreaInset(edge: .bottom) { nextBar.padding(.horizontal, 16).padding(.bottom, 8) }
    }

    private func reportLine(_ r: ImportReport) -> String {
        var parts: [String] = []
        if r.fixed > 0 { parts.append("\(r.fixed) fixed to fit") }
        if r.madeStill > 0 { parts.append("\(r.madeStill) animated made still") }
        if !r.skipped.isEmpty { parts.append("\(r.skipped.count) skipped") }
        return parts.joined(separator: " · ")
    }

    private func summary(packs: Int, sent: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(store.library.stickerCount.formatted()).font(.system(size: 40, weight: .bold).monospacedDigit())
                Text("stickers").font(.title3.weight(.semibold)).foregroundStyle(Theme.text2)
                Spacer()
            }
            ProgressView(value: Double(sent), total: Double(max(packs, 1))).tint(Theme.on)
            Text(sent == packs ? "All \(packs) packs are in WhatsApp" : "\(sent) of \(packs) packs added to WhatsApp")
                .font(.subheadline).foregroundStyle(Theme.text2)
                .accessibilityIdentifier("sp-packs")
        }
        .card(18)
    }

    @ViewBuilder private var nextBar: some View {
        if let next = store.nextPack {
            VStack(spacing: 6) {
                if store.chain {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.on)
                        Text("Adding all. In WhatsApp tap Add to WhatsApp, then ◀ Stickers at the top left: the next pack opens by itself.")
                            .font(.footnote.weight(.semibold)).multilineTextAlignment(.leading)
                        Button("Stop") { store.stopChain() }.font(.footnote.weight(.bold)).accessibilityIdentifier("sp-stop-all")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10).glass(20)
                } else if let j = store.justSent, let done = store.packs.first(where: { $0.id == j }) {
                    Text("Sent \(done.name(prefix: store.prefix)). Tap Add in WhatsApp, then come back.")
                        .font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 8).glassCapsule()
                }
                HStack(spacing: 8) {
                    Button { store.send(next) } label: {
                        VStack(spacing: 1) {
                            Label("Add \(next.name(prefix: store.prefix))", systemImage: "arrow.up.forward.app.fill").font(.headline)
                            Text("\(next.stickers.count) \(next.animated ? "animated " : "")stickers\(next.sentVersion != nil ? " · updated" : "")")
                                .font(.caption).opacity(0.8)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .glassButton(prominent: true).controlSize(.large)
                    if !store.chain {
                        Button { store.startChain() } label: {
                            VStack(spacing: 2) {
                                Image(systemName: "forward.fill").font(.headline)
                                Text("Add all").font(.caption2.weight(.semibold))
                            }
                            .padding(.vertical, 4).padding(.horizontal, 2)
                        }
                        .glassButton().controlSize(.large).accessibilityIdentifier("sp-add-all")
                    }
                }
            }
        } else if !store.packs.isEmpty {
            Label("Everything's in WhatsApp. You can delete this app; the stickers stay.", systemImage: "checkmark.seal.fill")
                .font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 10).glassCapsule()
        }
    }
}

struct PackCard: View {
    @Environment(Store.self) private var store
    var pack: Pack
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let preview = Array(pack.stickers.prefix(4))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(0..<4, id: \.self) { i in
                    if i < preview.count {
                        StickerThumb(url: store.url(for: preview[i]), size: 58).frame(maxWidth: .infinity)
                    } else {
                        Color.clear.frame(height: 58)
                    }
                }
            }
            .padding(8)
            .background(Theme.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(pack.name(prefix: store.prefix)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(pack.stickers.count) \(pack.animated ? "animated" : "stickers")").font(.caption).foregroundStyle(Theme.text2)
                }
                Spacer(minLength: 0)
                status
            }
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.radius))
    }

    @ViewBuilder private var status: some View {
        if pack.sent {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.on).font(.title3)
        } else if !pack.sendable {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).font(.title3)
        } else if pack.sentVersion != nil {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.orange).font(.title3)
        } else {
            Image(systemName: "circle").foregroundStyle(Theme.text3).font(.title3)
        }
    }
}

// MARK: - Pack

struct PackDetailView: View {
    @Environment(Store.self) private var store
    var packID: String
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        if let pack = store.packs.first(where: { $0.id == packID }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label(statusText(pack), systemImage: pack.sent ? "checkmark.circle.fill" : "circle.dashed")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(pack.sent ? Theme.on : Theme.text2)
                        Spacer()
                        Text("\(pack.stickers.count) of 30").font(.subheadline).foregroundStyle(Theme.text2)
                    }
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(pack.stickers, id: \.self) { id in
                            StickerThumb(url: store.url(for: id), size: 76, animated: pack.animated).frame(maxWidth: .infinity)
                        }
                    }
                    .card(12)
                    if !pack.sendable {
                        Label("WhatsApp needs at least 3 stickers in a pack. Import more and this one fills up.", systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 110)
            }
            .background { AmbientBackground() }
            .navigationTitle(pack.name(prefix: store.prefix))
            .toolbar {
                if pack.sentVersion != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { store.unmark(pack) } label: { Label("Mark as not added", systemImage: "arrow.uturn.backward") }
                        } label: { Image(systemName: "ellipsis") }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { store.send(pack) } label: {
                    Label(pack.sent ? "Add to WhatsApp again" : "Add to WhatsApp", systemImage: "arrow.up.forward.app.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .glassButton(prominent: !pack.sent).controlSize(.large).disabled(!pack.sendable)
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
    }

    private func statusText(_ p: Pack) -> String {
        if p.sent, let d = p.sentAt { return "Added \(d.formatted(.relative(presentation: .named)))" }
        if p.sentVersion != nil { return "New stickers since it was added" }
        return "Not added yet"
    }
}

// MARK: - Report

struct ReportView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(store.library.reports.enumerated().reversed()), id: \.offset) { _, r in
                    Section {
                        LabeledContent("Images in the zip", value: r.images.formatted())
                        LabeledContent("New stickers", value: r.added.formatted())
                        LabeledContent("Copies dropped", value: r.duplicates.formatted())
                        LabeledContent("Fixed to fit (size or format)", value: r.fixed.formatted())
                        LabeledContent("Animated made still", value: r.madeStill.formatted())
                        if r.ignored > 0 { LabeledContent("Other files ignored", value: r.ignored.formatted()) }
                        if !r.skipped.isEmpty {
                            DisclosureGroup("Skipped (\(r.skipped.count))") {
                                ForEach(r.skipped, id: \.self) { s in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.name).font(.footnote.monospaced()).lineLimit(1).truncationMode(.middle)
                                        Text(s.reason).font(.caption).foregroundStyle(Theme.text2)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("\(r.zipName) · \(r.date.formatted(date: .abbreviated, time: .shortened))")
                    } footer: {
                        if r.madeStill > 0 {
                            Text("Animated stickers over WhatsApp's limits (500 KB, 10 seconds, frames under 8 ms) are kept as a still of their first frame.")
                        }
                    }
                }
            }
            .navigationTitle("Import report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - iPhone sticker drawer

/// Entry to LiftView: the iPhone's own stickers (Messages, the emoji keyboard, Markup).
struct LiftCard: View {
    @Environment(Store.self) private var store
    var help: () -> Void
    @AppStorage("lift.index") private var savedIndex = 0

    var body: some View {
        let total = store.liftOrder.count
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "message.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(Accent.onAccent)
                    .frame(width: 36, height: 36).background(Theme.on, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("iPhone sticker drawer").font(.headline)
                    Text("For iMessage, the emoji keyboard and Markup").font(.caption).foregroundStyle(Theme.text2)
                }
            }
            Text("iOS only takes stickers one at a time, through Add Sticker. Your Pi can do the tapping (about 5 seconds each), or add favourites by hand.")
                .font(.subheadline).foregroundStyle(Theme.text2)
            HStack(spacing: 10) {
                Button { store.openLift() } label: {
                    Label(savedIndex > 0 ? "Open at \(min(savedIndex, max(total - 1, 0)) + 1)" : "Open", systemImage: "hand.tap")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                Button(action: help) { Label("With the Pi", systemImage: "cpu").frame(maxWidth: .infinity) }.glassButton()
            }
            .controlSize(.regular)
        }
        .card(16)
    }
}

/// How to let the Pi add every sticker (pi/imessage.py).
struct LiftHelpView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?
    static let base = "curl -fsSL https://raw.githubusercontent.com/PoRiFiRo123/sticker-port/main/pi/imessage.sh | bash -s"

    var body: some View {
        let total = store.liftOrder.count
        let hours = Double(total) * 5 / 3600
        NavigationStack {
            List {
                Section {
                    Text("Your Pi touches and holds each sticker in this app and taps Add Sticker, using Apple's test runner (WebDriverAgent). WhatsApp packs aren't touched.")
                        .font(.subheadline)
                }
                Section("Before you start") {
                    Row(n: 1, text: "Free 3 app slots: this app, plus 2 for WebDriverAgent. Remove Lights for now; it goes back after.")
                    Row(n: 2, text: "Plug the iPhone into the Pi that does the tapping with a data cable, and keep it unlocked with this app open. It keeps the screen on.")
                    Row(n: 3, text: "Animated stickers go in as stills. WhatsApp keeps them animated.")
                }
                Section {
                    command("install-wda", "Signs WebDriverAgent with your Apple ID and installs it over Wi-Fi")
                } header: { Text("On Frame (it has your Apple ID)") }
                Section {
                    command("setup", "USB pairing, the developer disk image, the tools")
                    command("probe", "Tries one sticker and checks Add Sticker shows up")
                    command("start", "Adds them all, in the background")
                    command("status", "How far it's got")
                } header: { Text("On the Pi with the cable (SSH)") } footer: {
                    Text("\(total.formatted()) stickers at about 5 s each is roughly \(hours < 1 ? "under an hour" : "\(Int(hours.rounded())) hours"). It picks up where it stopped if anything breaks.")
                }
                Section("When it's done") {
                    Text("Delete this app and WebDriverAgent. The stickers stay in the drawer and sync to your other Apple devices through iCloud.")
                        .font(.subheadline)
                }
            }
            .navigationTitle("Add with the Pi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func command(_ verb: String, _ what: String) -> some View {
        Button {
            UIPasteboard.general.string = "\(Self.base) \(verb)"
            copied = verb
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(verb).font(.body.monospaced().weight(.semibold)).foregroundStyle(Color.primary)
                    Spacer()
                    Image(systemName: copied == verb ? "checkmark" : "doc.on.doc").foregroundStyle(Theme.on)
                }
                Text(what).font(.caption).foregroundStyle(Theme.text2)
            }
        }
    }

    private struct Row: View {
        var n: Int
        var text: String
        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                Text("\(n)").font(.footnote.weight(.bold)).foregroundStyle(Theme.on)
                    .frame(width: 22, height: 22).background(Theme.on.opacity(0.15), in: Circle())
                Text(text).font(.subheadline)
            }
        }
    }
}
