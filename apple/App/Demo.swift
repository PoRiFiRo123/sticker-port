import SDWebImage
import SDWebImageWebPCoder
import UIKit

/// Made-up stickers for CI screenshots (`-StickersDemo YES -StickersState empty|importing|ready`). Nothing is saved
/// to the real library and sending only marks the pack.
@MainActor
enum Demo {
    static let symbols = ["face.smiling.inverse", "heart.fill", "star.fill", "hand.thumbsup.fill", "flame.fill", "party.popper.fill",
                          "cat.fill", "dog.fill", "bolt.fill", "moon.stars.fill", "sun.max.fill", "cup.and.saucer.fill",
                          "gamecontroller.fill", "music.note", "sparkles", "hands.clap.fill", "crown.fill", "balloon.2.fill"]
    static let colors: [UIColor] = [.systemGreen, .systemPink, .systemOrange, .systemBlue, .systemPurple, .systemTeal, .systemYellow, .systemRed, .systemIndigo]

    static func load(into store: Store, state: String) {
        switch state {
        case "empty":
            store.library = Library()
        case "importing":
            store.importing = ImportProgress(phase: "Checking stickers", done: 2_614, total: 4_127, added: 2_401, duplicates: 187, fixed: 23, skipped: 3)
        default:
            store.library = library(in: store)
            store.justSent = store.library.packs.first(where: \.sent).map(\.id)
        }
    }

    static func library(in store: Store) -> Library {
        let dir = store.stickerDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var ids: [String] = []
        for i in 0..<36 {
            let id = String(format: "demo%03d", i)
            let url = dir.appendingPathComponent("\(id).webp")
            if !FileManager.default.fileExists(atPath: url.path), let d = sticker(i) { try? d.write(to: url) }
            ids.append(id)
        }
        var lib = Library()
        // 4,012 stickers over 134 packs, the first few already added, a couple of animated packs at the end
        var stat: [String] = [], anim: [String] = []
        for n in 0..<3_940 { stat.append(ids[n % ids.count] + "#\(n)") }
        for n in 0..<72 { anim.append(ids[(n * 7) % ids.count] + "#a\(n)") }
        lib.packs = Packer.plan(existing: [], newStatic: stat, newAnimated: anim)
        for i in lib.packs.indices {
            lib.packs[i].stickers = lib.packs[i].stickers.map { String($0.prefix(7)) }
            if i < 12 { lib.packs[i].sentVersion = lib.packs[i].version; lib.packs[i].sentAt = Date().addingTimeInterval(Double(-600 * (12 - i))) }
        }
        for s in stat + anim { lib.stickers[s] = Sticker(id: s, animated: anim.contains(s), source: "\(s).webp", bytes: 42_000) }
        var r = ImportReport(zipName: "whatsappstickers.zip", images: 4_211, added: 4_012, duplicates: 187, fixed: 24, madeStill: 5, ignored: 2)
        r.skipped = [Skipped(name: "STK-20240611-WA0007.webp", reason: "Not an image the app can read"),
                     Skipped(name: "STK-20230102-WA0113.webp", reason: "Couldn't be shrunk under 100 KB")]
        lib.reports = [r]
        return lib
    }

    /// A die-cut sticker: a symbol on a coloured blob with a thick white border, 512×512 WebP.
    static func sticker(_ i: Int) -> Data? {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: fmt).image { ctx in
            let c = colors[i % colors.count]
            let rect = CGRect(x: 40, y: 40, width: 432, height: 432)
            let shape = i % 3 == 0 ? UIBezierPath(ovalIn: rect) : UIBezierPath(roundedRect: rect, cornerRadius: 110)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 8), blur: 16, color: UIColor.black.withAlphaComponent(0.25).cgColor)
            UIColor.white.setFill(); shape.fill()
            ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            c.setFill()
            (i % 3 == 0 ? UIBezierPath(ovalIn: rect.insetBy(dx: 22, dy: 22)) : UIBezierPath(roundedRect: rect.insetBy(dx: 22, dy: 22), cornerRadius: 90)).fill()
            let cfg = UIImage.SymbolConfiguration(pointSize: 210, weight: .bold)
            if let sym = UIImage(systemName: symbols[i % symbols.count], withConfiguration: cfg)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: 256 - s.width / 2, y: 256 - s.height / 2, width: s.width, height: s.height))
            }
        }
        return SDImageWebPCoder.shared.encodedData(with: img, format: .webP, options: [.encodeCompressionQuality: 0.8])
    }
}
