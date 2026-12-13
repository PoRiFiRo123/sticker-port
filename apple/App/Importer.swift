import CryptoKit
import Foundation
import ImageIO
import SDWebImage
import SDWebImageWebPCoder
import UIKit
import ZIPFoundation

/// Live counts while a zip is being worked through.
struct ImportProgress: Equatable {
    var phase = "Opening the zip"
    var done = 0
    var total = 0
    var added = 0
    var duplicates = 0
    var fixed = 0
    var skipped = 0
    var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }
}

struct ImportResult {
    var stickers: [Sticker]
    var report: ImportReport
}

enum ImportError: LocalizedError {
    case notZip, empty
    var errorDescription: String? {
        switch self {
        case .notZip: "That file isn't a zip the app can open."
        case .empty: "No sticker images were found in that zip."
        }
    }
}

/// Reads every image in the zip, one at a time (the zip is never unpacked to disk), and turns each into a sticker
/// WhatsApp accepts:
/// - a WebP that already meets the rules is kept byte for byte (most Android WhatsApp stickers do),
/// - anything else still (PNG, JPEG, a WebP of the wrong size or too big) is fitted onto 512×512 and re-encoded,
///   lowering the quality until it's under 100 KB,
/// - an animated one that breaks the rules (over 500 KB, over 10 s, a frame under 8 ms) becomes a still of its first frame.
enum Importer {
    static let imageExtensions: Set<String> = ["webp", "png", "jpg", "jpeg", "gif", "heic"]

    static func run(zip: URL, known: Set<String>, into dir: URL, progress: @escaping @Sendable (ImportProgress) -> Void) throws -> ImportResult {
        let archive: Archive
        do { archive = try Archive(url: zip, accessMode: .read) } catch { throw ImportError.notZip }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var report = ImportReport(zipName: zip.lastPathComponent)
        let entries = archive.filter { e in
            guard e.type == .file else { return false }
            let path = e.path
            let name = (path as NSString).lastPathComponent
            if path.hasPrefix("__MACOSX/") || name.hasPrefix(".") { return false }
            return imageExtensions.contains((name as NSString).pathExtension.lowercased())
        }
        report.ignored = archive.reduce(0) { $0 + ($1.type == .file ? 1 : 0) } - entries.count
        guard !entries.isEmpty else { throw ImportError.empty }

        var p = ImportProgress(phase: "Checking stickers", total: entries.count)
        progress(p)
        var seen = known
        var out: [Sticker] = []
        var lastReport = Date.distantPast

        for entry in entries {
            try Task.checkCancellation()
            let name = (entry.path as NSString).lastPathComponent
            autoreleasepool {
                var data = Data()
                do { _ = try archive.extract(entry, skipCRC32: true) { data.append($0) } } catch {
                    report.skipped.append(Skipped(name: name, reason: "Couldn't be read from the zip"))
                    return
                }
                let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                if seen.contains(id) { report.duplicates += 1; return }
                seen.insert(id)
                switch convert(data, name: name) {
                case .success(let c):
                    do { try c.data.write(to: dir.appendingPathComponent("\(id).webp"), options: .atomic) } catch {
                        report.skipped.append(Skipped(name: name, reason: "Couldn't be saved"))
                        return
                    }
                    out.append(Sticker(id: id, animated: c.animated, source: name, bytes: c.data.count))
                    if c.fixed { report.fixed += 1 }
                    if c.madeStill { report.madeStill += 1 }
                case .failure(let reason):
                    report.skipped.append(Skipped(name: name, reason: reason.message))
                }
            }
            p.done += 1
            p.added = out.count
            p.duplicates = report.duplicates
            p.fixed = report.fixed + report.madeStill
            p.skipped = report.skipped.count
            if Date().timeIntervalSince(lastReport) > 0.08 || p.done == p.total { progress(p); lastReport = Date() }
        }
        report.images = entries.count
        report.added = out.count
        return ImportResult(stickers: out, report: report)
    }

    struct Converted { var data: Data; var animated: Bool; var fixed: Bool; var madeStill: Bool }
    struct Reason: Error { var message: String }

    static func convert(_ data: Data, name: String) -> Result<Converted, Reason> {
        if let info = WebPInfo.read(data) {
            switch Rules.check(info, bytes: data.count) {
            case .ok:
                return .success(Converted(data: data, animated: info.animated && info.frames > 1, fixed: false, madeStill: false))
            case .fixStatic:
                guard let webp = stillWebP(from: data) else { return .failure(Reason(message: "Couldn't be shrunk under 100 KB")) }
                return .success(Converted(data: webp, animated: false, fixed: true, madeStill: false))
            case .makeStill:
                guard let webp = stillWebP(from: data) else { return .failure(Reason(message: "Animated and over WhatsApp's limits")) }
                return .success(Converted(data: webp, animated: false, fixed: false, madeStill: true))
            }
        }
        guard let webp = stillWebP(from: data) else { return .failure(Reason(message: "Not an image the app can read")) }
        let animatedSource = (name as NSString).pathExtension.lowercased() == "gif" && frameCount(data) > 1
        return .success(Converted(data: webp, animated: false, fixed: !animatedSource, madeStill: animatedSource))
    }

    // MARK: - Images

    static func frameCount(_ data: Data) -> Int {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return 0 }
        return CGImageSourceGetCount(src)
    }

    /// The first frame, decoded (ImageIO reads WebP since iOS 14; libwebp as a fallback).
    static func firstFrame(_ data: Data) -> CGImage? {
        if let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) { return img }
        return SDImageWebPCoder.shared.decodedImage(with: data, options: [.decodeFirstFrameOnly: true])?.cgImage
    }

    /// Draws the image centred in a transparent square, keeping its shape.
    static func fit(_ img: CGImage, side: Int) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let s = CGFloat(side)
        return UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: fmt).image { _ in
            let w = CGFloat(img.width), h = CGFloat(img.height)
            let k = min(s / w, s / h)
            let rect = CGRect(x: (s - w * k) / 2, y: (s - h * k) / 2, width: w * k, height: h * k)
            UIImage(cgImage: img).draw(in: rect)
        }
    }

    /// A 512×512 still WebP under 100 KB, or nil.
    static func stillWebP(from data: Data) -> Data? {
        guard let frame = firstFrame(data) else { return nil }
        let canvas = fit(frame, side: Rules.side)
        for q in [0.92, 0.85, 0.75, 0.65, 0.55, 0.45, 0.35, 0.25, 0.15] {
            if let d = SDImageWebPCoder.shared.encodedData(with: canvas, format: .webP, options: [.encodeCompressionQuality: q]),
               d.count <= Rules.staticMax { return d }
        }
        return nil
    }

    /// The 96×96 PNG WhatsApp shows in the sticker tray for a pack.
    static func trayPNG(from data: Data) -> Data? {
        // 96×96 RGBA is 36 KB raw, so the PNG is always under WhatsApp's 50 KB
        guard let frame = firstFrame(data), let png = fit(frame, side: Rules.traySide).pngData(), png.count <= Rules.trayMax else { return nil }
        return png
    }
}
