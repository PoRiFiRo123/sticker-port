import UIKit

/// Hands a pack to WhatsApp the way WhatsApp's own iOS sticker sample does: the pack goes on the pasteboard as JSON
/// under WhatsApp's type (local only, gone after 60 s), then whatsapp://stickerPack opens WhatsApp's "Add" sheet.
/// WhatsApp keeps its own copy, so the packs stay after this app is deleted.
enum WhatsApp {
    static let pasteboardType = "net.whatsapp.third-party.sticker-pack"
    static let addURL = URL(string: "whatsapp://stickerPack")!

    @MainActor static var installed: Bool { UIApplication.shared.canOpenURL(URL(string: "whatsapp://")!) }

    struct Payload {
        var identifier: String
        var name: String
        var publisher: String
        var tray: Data
        var stickers: [Data]
        var emoji: String
        var animated: Bool
    }

    /// The JSON WhatsApp reads (kept separate so tests can check it).
    static func json(_ p: Payload) -> [String: Any] {
        [
            "identifier": p.identifier,
            "name": String(p.name.prefix(128)),
            "publisher": String(p.publisher.prefix(128)),
            "tray_image": p.tray.base64EncodedString(),
            "animated_sticker_pack": p.animated,
            "stickers": p.stickers.map { ["image_data": $0.base64EncodedString(), "emojis": [p.emoji]] as [String: Any] },
        ]
    }

    @MainActor
    static func send(_ p: Payload) throws {
        guard installed else { throw SendError.noWhatsApp }
        let data = try JSONSerialization.data(withJSONObject: json(p))
        UIPasteboard.general.setItems([[pasteboardType: data]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
        UIApplication.shared.open(addURL)
    }

    enum SendError: LocalizedError {
        case noWhatsApp, tooFew, missing
        var errorDescription: String? {
            switch self {
            case .noWhatsApp: "WhatsApp isn't installed on this iPhone."
            case .tooFew: "WhatsApp needs at least 3 stickers in a pack."
            case .missing: "Some of this pack's sticker files are missing. Import the zip again."
            }
        }
    }
}
