import QuickLook
import SwiftUI
import UIKit
import VisionKit

/// Adding stickers to the iPhone's own sticker drawer (the one Messages, the emoji keyboard and Markup use).
/// Apps can't write to it; the only way in is iOS's "Add Sticker", which appears when you touch and hold the subject
/// of a picture. This screen shows one sticker at a time, prepared so that works well (see LiftRender), in one of two
/// viewers:
/// - "va": the picture with Apple's own subject-lift interaction (VisionKit) in this app,
/// - "ql": the same picture in Quick Look (what the Files app uses).
/// You can go through them by hand, or let the Pi do the tapping: it opens stickerport://lift?i=<n>&mode=<va|ql>,
/// touches and holds the picture and taps Add Sticker, then moves on (see pi/imessage.py).
struct LiftSession: Equatable {
    var index: Int
    var mode: String
}

extension Store {
    /// Every sticker, in pack order (the order the Pi goes through them).
    var liftOrder: [String] { library.packs.flatMap(\.stickers) }

    /// stickerport://lift?i=12&mode=va  (also: stickerport://lift?close=1)
    /// stickerport://whatsapp?pack=3      sends pack 3 (0-based, Packs order) to WhatsApp; ?pack omitted: just shows Packs
    func handleLink(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        Self.dismissPresented()
        if url.host == "whatsapp" {
            lift = nil
            chain = false
            selectTab = .packs
            if let k = Int(value("pack") ?? ""), packs.indices.contains(k) {
                let pack = packs[k]
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 500_000_000)   // let the app finish coming to the front
                    self.send(pack)
                }
            }
            return
        }
        if value("close") != nil { lift = nil; return }
        let total = liftOrder.count
        guard total > 0 else { error = "Import your stickers first."; return }
        let i = min(max(Int(value("i") ?? "") ?? UserDefaults.standard.integer(forKey: "lift.index"), 0), total - 1)
        lift = LiftSession(index: i, mode: value("mode") == "ql" ? "ql" : "va")
    }

    func openLift(at index: Int? = nil) {
        let total = liftOrder.count
        guard total > 0 else { return }
        let i = min(max(index ?? UserDefaults.standard.integer(forKey: "lift.index"), 0), total - 1)
        lift = LiftSession(index: i, mode: "va")
    }

    /// Anything iOS put on top of the app (the sticker drawer after Add Sticker, a share sheet, Quick Look).
    @MainActor static func dismissPresented() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for window in scenes.flatMap(\.windows) {
            if let root = window.rootViewController, root.presentedViewController != nil {
                root.dismiss(animated: false)
            }
        }
    }
}

struct LiftView: View {
    @Environment(Store.self) private var store
    var session: LiftSession
    @State private var rendered: LiftRender.Result?
    @State private var status = "loading"
    @State private var quickLook: URL?
    @AppStorage("lift.index") private var savedIndex = 0

    private var ids: [String] { store.liftOrder }
    private var bg: Color { Color(LiftRender.background) }

    var body: some View {
        let total = ids.count
        ZStack {
            bg.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Button { store.lift = nil } label: { Image(systemName: "xmark").font(.headline).padding(10) }
                        .glassButton().accessibilityIdentifier("sp-close")
                    Spacer()
                    Text("\(session.index + 1) of \(total)")
                        .font(.headline.monospacedDigit()).foregroundStyle(.white)
                        .accessibilityIdentifier("sp-index").accessibilityValue("\(session.index)")
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 16)
                Spacer(minLength: 0)
                if session.mode == "va", let r = rendered {
                    LiftImage(image: r.image, token: "\(session.index)") { found in
                        status = found ? "ready \(session.index)" : "nosubject \(session.index)"
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 560)
                    .accessibilityIdentifier("sp-image")
                    .padding(.horizontal, 8)
                } else if let r = rendered {
                    Image(uiImage: r.image).resizable().aspectRatio(1, contentMode: .fit).frame(maxWidth: 560).padding(.horizontal, 8)
                        .onTapGesture { quickLook = fileURL() }
                } else {
                    ProgressView().tint(.white).frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                }
                Spacer(minLength: 0)
                Text(hint).font(.footnote).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Text(status).font(.caption2.monospaced()).foregroundStyle(.white.opacity(0.35))
                    .accessibilityIdentifier("sp-state")
                HStack(spacing: 12) {
                    Button { go(-1) } label: { Label("Back", systemImage: "chevron.left").frame(maxWidth: .infinity) }
                        .glassButton().disabled(session.index == 0).accessibilityIdentifier("sp-back")
                    Button { go(1) } label: { Label("Next", systemImage: "chevron.right").frame(maxWidth: .infinity) }
                        .glassButton(prominent: true).disabled(session.index >= total - 1).accessibilityIdentifier("sp-next")
                }
                .controlSize(.large).padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .environment(\.colorScheme, .dark)
        .quickLookPreview($quickLook)
        .task(id: session) { await load() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var hint: String {
        session.mode == "ql"
            ? "In the preview, touch and hold the sticker, then tap Add Sticker."
            : "Touch and hold the sticker, then tap Add Sticker. It goes into the iPhone's sticker drawer."
    }

    private func go(_ step: Int) {
        let next = min(max(session.index + step, 0), max(ids.count - 1, 0))
        store.lift = LiftSession(index: next, mode: session.mode)
    }

    private func fileURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("sticker-\(session.index + 1).png")
    }

    private func load() async {
        status = "loading \(session.index)"
        rendered = nil
        quickLook = nil
        savedIndex = session.index
        let list = ids
        guard session.index < list.count else { status = "error \(session.index)"; return }
        let url = store.url(for: list[session.index])
        let result = await Task.detached(priority: .userInitiated) { () -> LiftRender.Result? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return LiftRender.render(data)
        }.value
        guard !Task.isCancelled else { return }
        guard let result else { status = "error \(session.index)"; return }
        rendered = result
        if session.mode == "ql" {
            let file = fileURL()
            try? result.image.pngData()?.write(to: file, options: .atomic)
            try? await Task.sleep(nanoseconds: 150_000_000)
            quickLook = file
            status = "ready \(session.index)"
        }
    }
}

/// The picture with Apple's subject lifting (touch and hold → Copy / Add Sticker / Share).
struct LiftImage: UIViewRepresentable {
    var image: UIImage
    /// Changes with the sticker, so a new one gets analysed.
    var token: String
    var onReady: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.isUserInteractionEnabled = true
        // take the space SwiftUI offers, not the picture's 800 pt
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            view.setContentHuggingPriority(.defaultLow, for: axis)
            view.setContentCompressionResistancePriority(.defaultLow, for: axis)
        }
        view.addInteraction(context.coordinator.interaction)
        context.coordinator.interaction.preferredInteractionTypes = [.imageSubject, .visualLookUp]
        return view
    }

    /// A square as big as the space allows.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        let side = min(proposal.width ?? 360, proposal.height ?? 360)
        return CGSize(width: side, height: side)
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        let c = context.coordinator
        guard c.token != token else { return }
        c.token = token
        view.image = image
        c.interaction.analysis = nil
        c.task?.cancel()
        let image = image, done = onReady
        c.task = Task { @MainActor in
            guard ImageAnalyzer.isSupported else { done(false); return }
            do {
                let analysis = try await c.analyzer.analyze(image, configuration: .init([.visualLookUp]))
                guard !Task.isCancelled else { return }
                c.interaction.analysis = analysis
                let subjects = await c.interaction.subjects
                guard !Task.isCancelled else { return }
                done(!subjects.isEmpty)
            } catch {
                done(false)
            }
        }
    }

    @MainActor final class Coordinator {
        let interaction = ImageAnalysisInteraction()
        let analyzer = ImageAnalyzer()
        var token = ""
        var task: Task<Void, Never>?
    }
}
