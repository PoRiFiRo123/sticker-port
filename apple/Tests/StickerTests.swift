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
