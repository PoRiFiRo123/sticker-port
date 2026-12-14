import CoreGraphics
import Foundation
import UIKit

/// Turns a sticker into the picture that iOS's own "Add Sticker" (touch and hold the subject) lifts cleanly:
/// - a white die-cut border around the sticker, made thick enough that separate parts (a character and its caption)
///   join into one shape, so iOS doesn't keep only part of it,
/// - on a flat dark background, so the white shape is the obvious subject,
/// - placed so the centre of the picture is on the sticker, so a touch-and-hold at the centre always hits it.
enum LiftRender {
    static let canvas = 800
    /// The sticker and its border fit in this square, centred.
    static let box = 600
    /// Never blow small stickers up more than this (they'd go soft).
    static let maxScale: CGFloat = 1.6
    static let background = UIColor(red: 0.13, green: 0.13, blue: 0.15, alpha: 1)
    /// Working size for the mask maths.
    static let side = 512
    static let borderRadii: [Double] = [9, 14, 20, 28, 38]

    struct Result {
        var image: UIImage
        /// Border thickness used, in 512-space pixels.
        var radius: Double
        /// Separate pieces left after the border (1 = one shape).
        var pieces: Int
    }

    static func render(_ data: Data) -> Result? {
        guard let frame = Importer.firstFrame(data) else { return nil }
        return render(frame)
    }

    static func render(_ frame: CGImage) -> Result? {
        let n = side
        guard var px = rgba(frame, side: n) else { return nil }
        let alpha = (0..<(n * n)).map { px[$0 * 4 + 3] }
        let solid = alpha.map { $0 > 24 }
        guard solid.contains(true) else { return nil }

        // Distance from every pixel to the sticker, then the thinnest border that makes one piece.
        let dist = distanceToSolid(solid, w: n, h: n)
        var radius = borderRadii[0]
        var shape = dist.map { $0 <= radius }
        var pieces = Mask.pieces(shape, w: n, h: n)
        for r in borderRadii.dropFirst() where pieces > 1 {
            radius = r
            shape = dist.map { $0 <= radius }
            pieces = Mask.pieces(shape, w: n, h: n)
        }

        // Where the shape sits, and how big to draw it.
        guard let bounds = Mask.bounds(shape, w: n, h: n) else { return nil }
        let scale = min(CGFloat(box) / CGFloat(max(bounds.width, bounds.height)), maxScale)
        let c = CGFloat(canvas)
        var offset = CGPoint(x: c / 2 - bounds.midX * scale, y: c / 2 - bounds.midY * scale)
        // Make sure the centre of the canvas lands on the shape: move the nearest shape pixel there if not.
        let centre = CGPoint(x: (c / 2 - offset.x) / scale, y: (c / 2 - offset.y) / scale)
        if let hit = Mask.nearest(shape, w: n, h: n, to: centre) {
            offset.x += (centre.x - CGFloat(hit.x) - 0.5) * scale
            offset.y += (centre.y - CGFloat(hit.y) - 0.5) * scale
            // keep the whole shape on the canvas with a little margin
            let margin: CGFloat = 16
            offset.x = min(max(offset.x, margin - bounds.minX * scale), c - margin - bounds.maxX * scale)
            offset.y = min(max(offset.y, margin - bounds.minY * scale), c - margin - bounds.maxY * scale)
        }

        // The white border as an image: soft 1px edge from the distance field.
        var border = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) {
            let a = max(0, min(1, radius + 0.75 - dist[i]))
            guard a > 0 else { continue }
            let v = UInt8(a * 255)
            border[i * 4] = v; border[i * 4 + 1] = v; border[i * 4 + 2] = v; border[i * 4 + 3] = v
        }
        guard let borderImage = cgImage(&border, side: n), let content = cgImage(&px, side: n) else { return nil }

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let out = UIGraphicsImageRenderer(size: CGSize(width: c, height: c), format: fmt).image { ctx in
            background.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: c, height: c))
            let g = ctx.cgContext
            g.interpolationQuality = .high
            // UIKit's context is flipped: draw CGImages through UIImage so they're the right way up
            let rect = CGRect(x: offset.x, y: offset.y, width: CGFloat(n) * scale, height: CGFloat(n) * scale)
            UIImage(cgImage: borderImage).draw(in: rect)
            UIImage(cgImage: content).draw(in: rect)
        }
        return Result(image: out, radius: radius, pieces: pieces)
    }

    // MARK: - Pixels

    /// The frame fitted into a side×side square, as premultiplied RGBA bytes (row 0 = top).
    static func rgba(_ img: CGImage, side n: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            let w = CGFloat(img.width), h = CGFloat(img.height), s = CGFloat(n)
            let k = min(s / w, s / h)
            // CGContext's origin is bottom-left; the buffer's first row is the top of the image either way
            ctx.draw(img, in: CGRect(x: (s - w * k) / 2, y: (s - h * k) / 2, width: w * k, height: h * k))
            return true
        }
        return ok ? bytes : nil
    }

    static func cgImage(_ bytes: inout [UInt8], side n: Int) -> CGImage? {
        let data = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Euclidean distance (in pixels) from each pixel to the nearest solid pixel (Felzenszwalb–Huttenlocher).
    static func distanceToSolid(_ solid: [Bool], w: Int, h: Int) -> [Double] {
        let big = 1e12
        var grid = solid.map { $0 ? 0.0 : big }
        let m = max(w, h)
        var f = [Double](repeating: 0, count: m), d = [Double](repeating: 0, count: m)
        var v = [Int](repeating: 0, count: m), z = [Double](repeating: 0, count: m + 1)
        func pass(_ count: Int) {
            var k = 0
            v[0] = 0; z[0] = -.infinity; z[1] = .infinity
            if count > 1 {
                for q in 1..<count {
                    var s: Double
                    repeat {
                        let p = v[k]
                        s = ((f[q] + Double(q * q)) - (f[p] + Double(p * p))) / Double(2 * q - 2 * p)
                        if s <= z[k] { k -= 1 } else { break }
                    } while k >= 0
                    k += 1
                    v[k] = q; z[k] = s; z[k + 1] = .infinity
                }
            }
            k = 0
            for q in 0..<count {
                while z[k + 1] < Double(q) { k += 1 }
                let p = v[k]
                d[q] = Double((q - p) * (q - p)) + f[p]
            }
        }
        for x in 0..<w {   // columns
            for y in 0..<h { f[y] = grid[y * w + x] }
            pass(h)
            for y in 0..<h { grid[y * w + x] = d[y] }
        }
        for y in 0..<h {   // rows
            for x in 0..<w { f[x] = grid[y * w + x] }
            pass(w)
            for x in 0..<w { grid[y * w + x] = d[x] }
        }
        return grid.map { $0.squareRoot() }
    }
}

/// Small binary-mask helpers (kept free of UIKit so the tests can poke them directly).
enum Mask {
    struct Bounds: Equatable {
        var minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat
        var width: CGFloat { maxX - minX }
        var height: CGFloat { maxY - minY }
        var midX: CGFloat { (minX + maxX) / 2 }
        var midY: CGFloat { (minY + maxY) / 2 }
    }

    static func bounds(_ m: [Bool], w: Int, h: Int) -> Bounds? {
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where m[y * w + x] {
            x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y)
        } }
        guard x1 >= 0 else { return nil }
        return Bounds(minX: CGFloat(x0), minY: CGFloat(y0), maxX: CGFloat(x1 + 1), maxY: CGFloat(y1 + 1))
    }

    /// Separate pieces, ignoring specks under 0.5% of the shape (a stray dot shouldn't thicken every border).
    static func pieces(_ m: [Bool], w: Int, h: Int) -> Int {
        var seen = [Bool](repeating: false, count: w * h)
        var sizes: [Int] = []
        var stack: [Int] = []
        for start in 0..<(w * h) where m[start] && !seen[start] {
            var size = 0
            stack.append(start); seen[start] = true
            while let i = stack.popLast() {
                size += 1
                let x = i % w, y = i / w
                if x > 0, m[i - 1], !seen[i - 1] { seen[i - 1] = true; stack.append(i - 1) }
                if x < w - 1, m[i + 1], !seen[i + 1] { seen[i + 1] = true; stack.append(i + 1) }
                if y > 0, m[i - w], !seen[i - w] { seen[i - w] = true; stack.append(i - w) }
                if y < h - 1, m[i + w], !seen[i + w] { seen[i + w] = true; stack.append(i + w) }
            }
            sizes.append(size)
        }
        let total = sizes.reduce(0, +)
        return sizes.filter { Double($0) >= Double(total) * 0.005 }.count
    }

    /// The shape pixel nearest to a point (in mask coordinates).
    static func nearest(_ m: [Bool], w: Int, h: Int, to p: CGPoint) -> (x: Int, y: Int)? {
        let cx = min(max(Int(p.x), 0), w - 1), cy = min(max(Int(p.y), 0), h - 1)
        if m[cy * w + cx] { return (cx, cy) }
        var best: (x: Int, y: Int)?
        var bestD = Int.max
        for y in 0..<h { for x in 0..<w where m[y * w + x] {
            let d = (x - cx) * (x - cx) + (y - cy) * (y - cy)
            if d < bestD { bestD = d; best = (x, y) }
        } }
        return best
    }
}
