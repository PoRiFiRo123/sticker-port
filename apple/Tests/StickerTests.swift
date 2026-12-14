import UIKit
import XCTest
@testable import Stickers

final class WebPInfoTests: XCTestCase {
    /// Builds a RIFF/WEBP file from chunks.
    func riff(_ chunks: [(String, [UInt8])]) -> Data {
        var body: [UInt8] = Array("WEBP".utf8)
        for (tag, payload) in chunks {
            body += Array(tag.utf8) + le(payload.count, 4) + payload
            if payload.count % 2 == 1 { body.append(0) }
        }
        return Data(Array("RIFF".utf8) + le(body.count, 4) + body)
    }
    func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8((v >> (8 * $0)) & 0xFF) } }

    func testLossyStill() {
        let vp8: [UInt8] = [0, 0, 0, 0x9D, 0x01, 0x2A] + le(512, 2) + le(512, 2)
        let i = WebPInfo.read(riff([("VP8 ", vp8)]))
        XCTAssertEqual(i, WebPInfo(width: 512, height: 512, animated: false, frames: 1, durations: []))
    }

    func testLosslessStill() {
        let bits = (300 - 1) | ((200 - 1) << 14)
        let i = WebPInfo.read(riff([("VP8L", [0x2F] + le(bits, 4))]))
        XCTAssertEqual(i?.width, 300)
        XCTAssertEqual(i?.height, 200)
        XCTAssertEqual(i?.animated, false)
    }

    func testAnimated() {
        let vp8x: [UInt8] = [0x12, 0, 0, 0] + le(511, 3) + le(511, 3)
        func frame(_ ms: Int) -> [UInt8] { [0, 0, 0, 0, 0, 0] + le(511, 3) + le(511, 3) + le(ms, 3) + [0] }
        let i = WebPInfo.read(riff([("VP8X", vp8x), ("ANIM", [0, 0, 0, 0, 0, 0]), ("ANMF", frame(100)), ("ANMF", frame(40))]))
        XCTAssertEqual(i?.animated, true)
        XCTAssertEqual(i?.frames, 2)
        XCTAssertEqual(i?.totalDuration, 140)
        XCTAssertEqual(i?.shortestFrame, 40)
        XCTAssertEqual(Rules.check(i!, bytes: 200_000), .ok)
        XCTAssertEqual(Rules.check(i!, bytes: 600_000), .makeStill)
    }

    func testNotWebP() {
        XCTAssertNil(WebPInfo.read(Data("hello world, not a webp file".utf8)))
    }

    func testRules() {
        let ok = WebPInfo(width: 512, height: 512, animated: false, frames: 1, durations: [])
        XCTAssertEqual(Rules.check(ok, bytes: 90_000), .ok)
        XCTAssertEqual(Rules.check(ok, bytes: 120_000), .fixStatic)
        XCTAssertEqual(Rules.check(WebPInfo(width: 400, height: 512, animated: false, frames: 1, durations: []), bytes: 10), .fixStatic)
        let fast = WebPInfo(width: 512, height: 512, animated: true, frames: 2, durations: [5, 100])
        XCTAssertEqual(Rules.check(fast, bytes: 10), .makeStill)
        let long = WebPInfo(width: 512, height: 512, animated: true, frames: 2, durations: [6_000, 6_000])
        XCTAssertEqual(Rules.check(long, bytes: 10), .makeStill)
    }
}

final class PackerTests: XCTestCase {
    func ids(_ n: Int, _ p: String = "s") -> [String] { (0..<n).map { "\(p)\($0)" } }

    func testSplitsIntoThirties() {
        let packs = Packer.plan(existing: [], newStatic: ids(65), newAnimated: ids(31, "a"))
        let still = packs.filter { !$0.animated }.map(\.stickers.count)
        let anim = packs.filter(\.animated).map(\.stickers.count)
        XCTAssertEqual(still, [30, 30, 5])
        XCTAssertEqual(anim, [28, 3], "the 1 left over borrows 2 so every pack has at least 3")
        XCTAssertTrue(packs.allSatisfy(\.sendable))
        XCTAssertEqual(Set(packs.map(\.id)).count, packs.count)
        XCTAssertEqual(packs.flatMap(\.stickers).count, 96)
    }

    func testTopsUpLastPackAndMarksItForResend() {
        var packs = Packer.plan(existing: [], newStatic: ids(40), newAnimated: [])
        for i in packs.indices { packs[i].sentVersion = packs[i].version }
        XCTAssertTrue(packs.allSatisfy(\.sent))
        let more = Packer.plan(existing: packs, newStatic: ids(25, "n"), newAnimated: [])
        XCTAssertEqual(more.map(\.stickers.count), [30, 30, 5])
        XCTAssertTrue(more[0].sent, "a full pack already in WhatsApp is left alone")
        XCTAssertFalse(more[1].sent, "the topped-up pack is offered again")
        XCTAssertEqual(more[1].id, packs[1].id, "same identifier, so WhatsApp updates it")
        XCTAssertEqual(more[2].number, 3)
    }

    func testTooFewOverall() {
        let packs = Packer.plan(existing: [], newStatic: ids(2), newAnimated: [])
        XCTAssertEqual(packs.count, 1)
        XCTAssertFalse(packs[0].sendable)
    }
}

final class ConvertTests: XCTestCase {
    func png(_ w: Int, _ h: Int) -> Data {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { c in
            UIColor.systemPink.setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            UIColor.white.setFill(); c.fill(CGRect(x: w / 4, y: h / 4, width: w / 2, height: h / 2))
        }.pngData()!
    }

    func testPNGBecomesValidStill() throws {
        guard case .success(let c) = Importer.convert(png(800, 600), name: "x.png") else { return XCTFail("not converted") }
        let info = try XCTUnwrap(WebPInfo.read(c.data))
        XCTAssertEqual(info.width, 512)
        XCTAssertEqual(info.height, 512)
        XCTAssertFalse(c.animated)
        XCTAssertTrue(c.fixed)
        XCTAssertLessThanOrEqual(c.data.count, Rules.staticMax)
        XCTAssertEqual(Rules.check(info, bytes: c.data.count), .ok)
    }

    func testValidWebPIsKeptAsIs() throws {
        guard case .success(let first) = Importer.convert(png(512, 512), name: "x.png") else { return XCTFail() }
        guard case .success(let again) = Importer.convert(first.data, name: "x.webp") else { return XCTFail() }
        XCTAssertEqual(again.data, first.data)
        XCTAssertFalse(again.fixed)
    }

    func testGarbageIsSkipped() {
        if case .success = Importer.convert(Data(repeating: 7, count: 100), name: "x.webp") { XCTFail("should be skipped") }
    }

    func testTrayIsSmallPNG() throws {
        let tray = try XCTUnwrap(Importer.trayPNG(from: png(512, 512)))
        XCTAssertLessThanOrEqual(tray.count, Rules.trayMax)
        XCTAssertEqual(UIImage(data: tray)?.size, CGSize(width: 96, height: 96))
    }

    func testWhatsAppJSON() {
        let j = WhatsApp.json(.init(identifier: "a.b.s1", name: "My Stickers 1", publisher: "Nishit", tray: Data([1]),
                                    stickers: [Data([2]), Data([3]), Data([4])], emoji: "🙂", animated: false))
        XCTAssertEqual(j["identifier"] as? String, "a.b.s1")
        XCTAssertEqual(j["animated_sticker_pack"] as? Bool, false)
        let stickers = j["stickers"] as? [[String: Any]]
        XCTAssertEqual(stickers?.count, 3)
        XCTAssertEqual(stickers?.first?["emojis"] as? [String], ["🙂"])
        XCTAssertEqual(stickers?.first?["image_data"] as? String, Data([2]).base64EncodedString())
    }
}

final class LiftRenderTests: XCTestCase {
    func testDistanceField() {
        // one row: solid at 0 and 6
        let d = LiftRender.distanceToSolid([true, false, false, false, false, false, true], w: 7, h: 1)
        XCTAssertEqual(d, [0, 1, 2, 3, 2, 1, 0])
        let grid = LiftRender.distanceToSolid([false, false, false, false, true, false, false, false, false], w: 3, h: 3)
        XCTAssertEqual(grid[0], 2.0.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(grid[1], 1, accuracy: 1e-9)
    }

    func testPieces() {
        var m = [Bool](repeating: false, count: 100)
        for i in [0, 1, 10, 11] { m[i] = true }         // a 2×2 block top-left
        for i in [88, 89, 98, 99] { m[i] = true }       // and bottom-right
        XCTAssertEqual(Mask.pieces(m, w: 10, h: 10), 2)
        XCTAssertEqual(Mask.bounds(m, w: 10, h: 10), Mask.Bounds(minX: 0, minY: 0, maxX: 10, maxY: 10))
    }

    /// A character and a caption 40 px apart become one shape, the canvas centre is on the sticker, not the background.
    func testCaptionAndFigureBecomeOnePiece() throws {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let png = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: fmt).image { _ in
            UIColor.systemOrange.setFill()
            UIBezierPath(ovalIn: CGRect(x: 156, y: 40, width: 200, height: 200)).fill()   // the figure
            UIColor.systemBlue.setFill()
            UIBezierPath(rect: CGRect(x: 96, y: 280, width: 320, height: 60)).fill()      // the caption, 40 px below
        }.pngData()!
        let r = try XCTUnwrap(LiftRender.render(png))
        XCTAssertEqual(r.pieces, 1)
        XCTAssertGreaterThan(r.radius, LiftRender.borderRadii[0])
        XCTAssertEqual(r.image.size, CGSize(width: LiftRender.canvas, height: LiftRender.canvas))
        let centre = try XCTUnwrap(pixel(r.image, x: LiftRender.canvas / 2, y: LiftRender.canvas / 2))
        let bg = LiftRender.background.cgColor.components!
        let isBackground = abs(Double(centre.0) / 255 - bg[0]) < 0.03 && abs(Double(centre.1) / 255 - bg[1]) < 0.03
        XCTAssertFalse(isBackground, "the centre should be on the sticker")
    }

    func testEmptyImageIsNil() {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let png = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: fmt).image { _ in }.pngData()!
        XCTAssertNil(LiftRender.render(png))
    }

    private func pixel(_ image: UIImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8)? {
        guard let cg = image.cgImage else { return nil }
        var p = [UInt8](repeating: 0, count: 4)
        let ok = p.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            // put pixel (x, y) (top-left origin) at the context's single pixel
            ctx.draw(cg, in: CGRect(x: -x, y: -(cg.height - 1 - y), width: cg.width, height: cg.height))
            return true
        }
        return ok ? (p[0], p[1], p[2]) : nil
    }
}

final class LiftLinkTests: XCTestCase {
    @MainActor func testLinkPicksIndexAndMode() {
        let store = Store()
        store.library.packs = Packer.plan(existing: [], newStatic: (0..<40).map { "s\($0)" }, newAnimated: [])
        store.handleLink(URL(string: "stickerport://lift?i=12&mode=ql")!)
        XCTAssertEqual(store.lift, LiftSession(index: 12, mode: "ql"))
        store.handleLink(URL(string: "stickerport://lift?i=999")!)
        XCTAssertEqual(store.lift, LiftSession(index: 39, mode: "va"), "clamped to the last sticker, va by default")
        store.handleLink(URL(string: "stickerport://lift?close=1")!)
        XCTAssertNil(store.lift)
    }

    @MainActor func testWhatsAppLinkShowsPacksAndStopsAddAll() {
        let store = Store()
        store.library.packs = Packer.plan(existing: [], newStatic: (0..<40).map { "s\($0)" }, newAnimated: [])
        store.lift = LiftSession(index: 3, mode: "va")
        store.chain = true
        store.handleLink(URL(string: "stickerport://whatsapp")!)
        XCTAssertNil(store.lift, "the sticker viewer closes")
        XCTAssertFalse(store.chain, "the Pi takes over from Add all")
        XCTAssertEqual(store.selectTab, .packs)
    }
}
