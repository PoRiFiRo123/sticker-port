import Foundation

/// What WhatsApp checks, read straight from a WebP file's RIFF chunks (no decoding).
struct WebPInfo: Equatable {
    var width: Int
    var height: Int
    var animated: Bool
    var frames: Int
    /// Each frame's duration in milliseconds (animated only).
    var durations: [Int]

    var totalDuration: Int { durations.reduce(0, +) }
    var shortestFrame: Int { durations.min() ?? 0 }

    /// nil when it isn't a WebP or is cut short.
    static func read(_ d: Data) -> WebPInfo? {
        let b = [UInt8](d.prefix(64 * 1024 * 1024))
        guard b.count >= 20, ascii(b, 0) == "RIFF", ascii(b, 8) == "WEBP" else { return nil }
        var info: WebPInfo?
        var pos = 12
        while pos + 8 <= b.count {
            let tag = ascii(b, pos)
            let size = le(b, pos + 4, 4)
            let p = pos + 8
            guard p <= b.count else { break }
            let avail = min(size, b.count - p)
            switch tag {
            case "VP8X" where avail >= 10:
                let animated = b[p] & 0x02 != 0
                info = WebPInfo(width: le(b, p + 4, 3) + 1, height: le(b, p + 7, 3) + 1, animated: animated, frames: animated ? 0 : 1, durations: [])
            case "VP8 " where avail >= 10:
                if info == nil, b[p + 3] == 0x9D, b[p + 4] == 0x01, b[p + 5] == 0x2A {
                    info = WebPInfo(width: le(b, p + 6, 2) & 0x3FFF, height: le(b, p + 8, 2) & 0x3FFF, animated: false, frames: 1, durations: [])
                }
            case "VP8L" where avail >= 5:
                if info == nil, b[p] == 0x2F {
                    let bits = le(b, p + 1, 4)
                    info = WebPInfo(width: (bits & 0x3FFF) + 1, height: ((bits >> 14) & 0x3FFF) + 1, animated: false, frames: 1, durations: [])
                }
            case "ANMF" where avail >= 16:
                info?.frames += 1
                info?.durations.append(le(b, p + 12, 3))
            default: break
            }
            pos = p + size + (size & 1)
        }
        guard var i = info, i.width > 0, i.height > 0 else { return nil }
        if i.animated && i.frames == 0 { i.frames = 1 }
        return i
    }

    private static func ascii(_ b: [UInt8], _ at: Int) -> String {
        guard at + 4 <= b.count else { return "" }
        return String(bytes: b[at..<at + 4], encoding: .ascii) ?? ""
    }

    private static func le(_ b: [UInt8], _ at: Int, _ n: Int) -> Int {
        guard at + n <= b.count else { return 0 }
        var v = 0
        for k in 0..<n { v |= Int(b[at + k]) << (8 * k) }
        return v
    }
}

/// WhatsApp's sticker rules (from its official sticker sample apps).
enum Rules {
    static let side = 512
    static let staticMax = 100 * 1024
    static let animatedMax = 500 * 1024
    static let trayMax = 50 * 1024
    static let traySide = 96
    static let minFrameMs = 8
    static let maxDurationMs = 10_000
    static let perPack = 30
    static let minPerPack = 3

    enum Verdict: Equatable { case ok, fixStatic, makeStill }

    /// What to do with a WebP straight out of the zip.
    static func check(_ info: WebPInfo, bytes: Int) -> Verdict {
        let square = info.width == side && info.height == side
        if info.animated && info.frames > 1 {
            let fine = square && bytes <= animatedMax && info.shortestFrame >= minFrameMs && info.totalDuration <= maxDurationMs
            return fine ? .ok : .makeStill
        }
        return square && bytes <= staticMax && !info.animated ? .ok : .fixStatic
    }
}
