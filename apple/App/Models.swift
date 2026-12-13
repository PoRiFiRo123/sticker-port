import Foundation

/// One cleaned-up sticker, saved as stickers/<id>.webp. The id is the SHA-256 of the original file, so the same
/// sticker found twice (Android keeps copies) is only kept once, even across imports.
struct Sticker: Codable, Identifiable, Hashable {
    var id: String
    var animated: Bool
    /// The file name in the zip, for the report.
    var source: String
    var bytes: Int
}

/// A WhatsApp sticker pack: 3–30 stickers, all animated or all still.
struct Pack: Codable, Identifiable, Hashable {
    /// WhatsApp's identifier for the pack. Sending the same identifier again updates the pack in WhatsApp.
    var id: String
    var number: Int
    var animated: Bool
    var stickers: [String]
    /// Goes up when stickers are added, so a pack that was sent is offered again.
    var version: Int = 1
    var sentVersion: Int?
    var sentAt: Date?

    var sent: Bool { sentVersion == version }
    var sendable: Bool { stickers.count >= Rules.minPerPack && stickers.count <= Rules.perPack }
    func name(prefix: String) -> String { "\(prefix) \(animated ? "Animated " : "")\(number)" }
}

struct Skipped: Codable, Hashable {
    var name: String
    var reason: String
}

/// What the last import did, shown on the Report page.
struct ImportReport: Codable, Hashable {
    var date = Date()
    var zipName = ""
    var images = 0
    var added = 0
    var duplicates = 0
    var fixed = 0
    var madeStill = 0
    var ignored = 0
    var skipped: [Skipped] = []
}

struct Library: Codable {
    var stickers: [String: Sticker] = [:]
    var packs: [Pack] = []
    var reports: [ImportReport] = []

    var stickerCount: Int { stickers.count }
    var sentCount: Int { packs.filter(\.sent).count }
}

/// Splits stickers into packs of up to 30. Existing packs keep their stickers (so packs already in WhatsApp stay as they
/// are); new stickers first top up the last pack of their kind (it's offered again as an update), then fill new packs.
/// A last pack left with 1–2 stickers borrows from the one before it, so every pack has at least 3.
enum Packer {
    static func plan(existing: [Pack], newStatic: [String], newAnimated: [String], idPrefix: String = "tech.nishitrk.stickers") -> [Pack] {
        var packs = existing
        for (animated, ids) in [(false, newStatic), (true, newAnimated)] where !ids.isEmpty {
            var queue = ids[...]
            // top up the last pack of this kind
            if let i = packs.lastIndex(where: { $0.animated == animated }), packs[i].stickers.count < Rules.perPack {
                let room = Rules.perPack - packs[i].stickers.count
                packs[i].stickers += queue.prefix(room)
                queue = queue.dropFirst(room)
                packs[i].version += 1
            }
            var number = (packs.filter { $0.animated == animated }.map(\.number).max() ?? 0)
            while !queue.isEmpty {
                number += 1
                let take = Array(queue.prefix(Rules.perPack))
                queue = queue.dropFirst(take.count)
                packs.append(Pack(id: "\(idPrefix).\(animated ? "a" : "s")\(number)", number: number, animated: animated, stickers: take))
            }
            balanceLast(&packs, animated: animated)
        }
        return packs
    }

    /// If the last pack of a kind has fewer than 3, move stickers into it from the pack before (if that one can spare them).
    static func balanceLast(_ packs: inout [Pack], animated: Bool) {
        let idx = packs.indices.filter { packs[$0].animated == animated }
        guard idx.count >= 2 else { return }
        let last = idx[idx.count - 1], prev = idx[idx.count - 2]
        let need = Rules.minPerPack - packs[last].stickers.count
        guard need > 0, packs[prev].stickers.count - need >= Rules.minPerPack else { return }
        let moved = Array(packs[prev].stickers.suffix(need))
        packs[prev].stickers.removeLast(need)
        packs[last].stickers.insert(contentsOf: moved, at: 0)
        packs[prev].version += 1
        packs[last].version += 1
    }
}
