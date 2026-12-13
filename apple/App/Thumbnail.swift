import ImageIO
import SwiftUI
import UIKit

/// Small decoded copies of stickers, made off the main thread so a grid of hundreds scrolls smoothly.
final class Thumbs: @unchecked Sendable {
    static let shared = Thumbs()
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.countLimit = 600 }

    func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    func load(_ url: URL, size: CGFloat) async -> UIImage? {
        let key = "\(url.lastPathComponent)@\(Int(size))"
        if let hit = cached(key) { return hit }
        let img = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceThumbnailMaxPixelSize: size * 3,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return UIImage(cgImage: cg) }
            return (try? Data(contentsOf: url)).flatMap { Importer.firstFrame($0) }.map { UIImage(cgImage: $0) }
        }.value
        if let img { cache.setObject(img, forKey: key as NSString) }
        return img
    }
}

struct StickerThumb: View {
    var url: URL
    var size: CGFloat
    var animated = false
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).fill(Theme.fill)
            }
            if animated {
                Image(systemName: "play.fill").font(.system(size: max(8, size * 0.13), weight: .bold))
                    .foregroundStyle(.white).padding(max(3, size * 0.05)).background(.black.opacity(0.45), in: Circle())
            }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            if let hit = Thumbs.shared.cached("\(url.lastPathComponent)@\(Int(size))") { image = hit; return }
            image = await Thumbs.shared.load(url, size: size)
        }
    }
}
