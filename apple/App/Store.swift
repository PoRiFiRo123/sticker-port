import Foundation
import Observation
import SwiftUI
import UIKit

/// Everything the app knows: the sticker library on disk, the packs, the import in progress, and sending.
@Observable @MainActor
final class Store {
    var library = Library()
    var importing: ImportProgress?
    var error: String?
    var toast: String?
    /// The pack just handed to WhatsApp; when the app comes back, the home screen offers the next one.
    var justSent: String?
    /// The full-screen "add to the iPhone's sticker drawer" viewer, when open (see LiftView).
    var lift: LiftSession?
    /// "Add all": each time the app is back from WhatsApp, the next pack goes over by itself (Stop ends it).
    var chain = false
    /// A tab a deep link asks for; RootView switches to it.
    var selectTab: AppTab?
    var demo = false
    private var work: Task<Result<ImportResult, Error>, Never>?

    /// Pack names are "<prefix> 1", "<prefix> Animated 1"…
    var prefix = UserDefaults.standard.string(forKey: "stickers.prefix") ?? "My Stickers" {
        didSet { UserDefaults.standard.set(prefix, forKey: "stickers.prefix") }
    }
    var publisher = UserDefaults.standard.string(forKey: "stickers.publisher") ?? "Nishit" {
        didSet { UserDefaults.standard.set(publisher, forKey: "stickers.publisher") }
    }
    /// WhatsApp wants an emoji on every sticker (it uses them for suggestions); one for all of them.
    var emoji = UserDefaults.standard.string(forKey: "stickers.emoji") ?? "🙂" {
        didSet { UserDefaults.standard.set(emoji, forKey: "stickers.emoji") }
    }

    let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Stickers", isDirectory: true)
    }()
    var stickerDir: URL { root.appendingPathComponent("stickers", isDirectory: true) }
    private var libraryFile: URL { root.appendingPathComponent("library.json") }

    var packs: [Pack] { library.packs }
    var nextPack: Pack? { library.packs.first { !$0.sent && $0.sendable } }
    var lastReport: ImportReport? { library.reports.last }

    func start() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-StickersDemo") { demo = true; Demo.load(into: self, state: Self.arg("-StickersState") ?? "ready"); return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: libraryFile), let lib = try? JSONDecoder().decode(Library.self, from: d) { library = lib }
    }

    nonisolated static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    func save() {
        guard !demo else { return }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(library).write(to: libraryFile, options: .atomic)
        } catch { self.error = "Couldn't save: \(error.localizedDescription)" }
    }

    func url(for sticker: String) -> URL { stickerDir.appendingPathComponent("\(sticker).webp") }

    // MARK: - Import

    /// Copies the zip in (the picked file may only be readable for a moment), then works through it off the main thread.
    func importZip(_ picked: URL, scoped: Bool) {
        guard importing == nil else { return }
        let inbox = root.appendingPathComponent("incoming.zip")
        do {
            let ok = scoped ? picked.startAccessingSecurityScopedResource() : false
            defer { if ok { picked.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: inbox)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: picked, to: inbox)
        } catch {
            self.error = "Couldn't open the zip: \(error.localizedDescription)"
            return
        }
        let name = picked.lastPathComponent
        importing = ImportProgress()
        UIApplication.shared.isIdleTimerDisabled = true
        let known = Set(library.stickers.keys), dir = stickerDir
        let bg = UIApplication.shared.beginBackgroundTask(withName: "import")
        let work = Task.detached(priority: .userInitiated) { () -> Result<ImportResult, Error> in
            Result {
                try Importer.run(zip: inbox, known: known, into: dir) { p in
                    Task { @MainActor [weak self] in if self?.importing != nil { self?.importing = p } }
                }
            }
        }
        self.work = work
        Task {
            let result = await work.value
            self.work = nil
            try? FileManager.default.removeItem(at: inbox)
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(bg)
            switch result {
            case .success(var r):
                r.report.zipName = name
                finish(r)
            case .failure(let e):
                if !(e is CancellationError) { self.error = e.localizedDescription }
            }
            importing = nil
        }
    }

    func cancelImport() { work?.cancel() }

    private func finish(_ r: ImportResult) {
        for s in r.stickers { library.stickers[s.id] = s }
        library.packs = Packer.plan(existing: library.packs,
                                    newStatic: r.stickers.filter { !$0.animated }.map(\.id),
                                    newAnimated: r.stickers.filter(\.animated).map(\.id))
        library.reports.append(r.report)
        save()
        toast = r.stickers.isEmpty ? "Nothing new in that zip" : "\(r.stickers.count) stickers ready in \(library.packs.count) packs"
    }

    // MARK: - Send

    func send(_ pack: Pack) {
        guard !demo else { mark(pack); return }
        do {
            guard pack.sendable else { throw WhatsApp.SendError.tooFew }
            let files = try pack.stickers.map { try Data(contentsOf: url(for: $0)) }
            guard let first = files.first, let tray = Importer.trayPNG(from: first) else { throw WhatsApp.SendError.missing }
            try WhatsApp.send(.init(identifier: pack.id, name: pack.name(prefix: prefix), publisher: publisher,
                                    tray: tray, stickers: files, emoji: emoji.isEmpty ? "🙂" : String(emoji.prefix(1)), animated: pack.animated))
            mark(pack)
        } catch let e as WhatsApp.SendError {
            self.error = e.errorDescription
            chain = false
        } catch {
            self.error = WhatsApp.SendError.missing.errorDescription
            chain = false
        }
    }

    /// WhatsApp doesn't tell the app whether you tapped Add, so a pack counts as sent once it's been handed over.
    /// "Mark as not added" on the pack page undoes it.
    private func mark(_ pack: Pack) {
        guard let i = library.packs.firstIndex(where: { $0.id == pack.id }) else { return }
        library.packs[i].sentVersion = library.packs[i].version
        library.packs[i].sentAt = Date()
        justSent = pack.id
        save()
    }

    // MARK: - Add all

    func startChain() {
        guard let next = nextPack else { return }
        chain = true
        send(next)
    }

    func stopChain() { chain = false }

    /// The app is in front again during "Add all": send the next pack, or finish.
    func continueChain() {
        guard chain else { return }
        guard let next = nextPack else {
            chain = false
            toast = "All \(library.packs.count) packs went to WhatsApp"
            return
        }
        send(next)
    }

    func unmark(_ pack: Pack) {
        guard let i = library.packs.firstIndex(where: { $0.id == pack.id }) else { return }
        library.packs[i].sentVersion = nil
        library.packs[i].sentAt = nil
        save()
    }

    func markAllUnsent() {
        for i in library.packs.indices { library.packs[i].sentVersion = nil; library.packs[i].sentAt = nil }
        save()
    }

    /// Deletes every sticker and pack from this app. Packs already in WhatsApp stay there.
    func reset() {
        try? FileManager.default.removeItem(at: root)
        library = Library()
        justSent = nil
        save()
    }

    var diskBytes: Int { library.stickers.values.reduce(0) { $0 + $1.bytes } }
}
