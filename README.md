# Sticker Port

Moves your Android WhatsApp stickers to WhatsApp on iPhone. Give it the zip of your old `WhatsApp Stickers` folder;
it does the rest and hands the stickers to WhatsApp as packs.

## Use it

1. Install `Stickers.ipa` from the [latest release](https://github.com/PoRiFiRo123/sticker-port/releases/latest)
   with pi-sideload, iloader or Sideloadly (free Apple ID, 1 app slot).
2. Open **Stickers** › **Choose zip** and pick the zip (Google Drive shows up in the picker under Browse),
   or in the Google Drive app tap ⋯ on the zip › **Open in** › **Stickers**.
3. Wait for it to finish (keep the app open; thousands of stickers take a minute or two).
4. Tap **Add My Stickers 1** › WhatsApp opens › **Add to WhatsApp**. Come back and repeat for each pack.
5. When every pack is in, delete the app if you want the slot back. WhatsApp keeps its own copy of the stickers.

## What it does to the zip

- Reads every `.webp`, `.png`, `.jpg`, `.gif` and `.heic` in it (folders are fine; other files are ignored).
- Drops exact copies (Android often saves the same sticker more than once), also across later imports.
- Keeps stickers that already meet WhatsApp's rules byte for byte. Fixes the rest: still images are fitted onto 512×512
  and re-encoded as WebP under 100 KB; animated ones over WhatsApp's limits (500 KB, 10 s, frames under 8 ms) become a still
  of their first frame. Anything unreadable is listed in the import report.
- Packs them 30 at a time, still and animated apart (WhatsApp doesn't allow mixing), at least 3 per pack.
- Importing another zip later tops up the last pack (it's offered again as an update) and adds new packs.

## All packs into WhatsApp

WhatsApp takes one pack per hand-off, so there's no single "add everything". Two ways to not do 135 by hand:

- **Add all** (next to the Add button): each time you come back from WhatsApp (tap Add to WhatsApp, then ◀ Stickers
  at the top left), the next pack opens by itself. Stop ends it.
- **The Pi does it** (same setup as below, iPhone on its USB): `… | bash -s whatsapp` opens each pack, taps
  Allow Paste if iOS asks, and taps Add to WhatsApp — about 5 s a pack. `status`, `stop`, `whatsapp retry`.

Tip: Settings › Apps › WhatsApp › Paste from Other Apps › Allow saves a tap per pack.

## iPhone sticker drawer (iMessage, emoji keyboard, Markup)

iOS has no way for an app to add stickers to its own drawer; the only way in is **Add Sticker**, which appears when you
touch and hold the subject of a picture. So the app shows each sticker prepared for that (white die-cut border so a
caption and figure lift as one shape, on a flat dark background, centred on the sticker) and your Pi does the tapping
with WebDriverAgent, the way Apple's UI tests drive an iPhone:

1. Free 3 app slots (Sticker Port + 2 for WebDriverAgent).
2. On the Pi with [pi-sideload](https://github.com/PoRiFiRo123/pi-sideload) (Frame), which signs it with your Apple ID,
   with the iPhone unlocked on the same Wi-Fi:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/PoRiFiRo123/sticker-port/main/pi/imessage.sh | bash -s install-wda
   ```
   Tapping the WebDriverAgent icon just closes it: it's a test runner that only the Pi can start (over USB).
3. Plug the iPhone into a 64-bit Pi (Raspberry Pi OS Bookworm or newer; Frame or any other) with a data cable, unlock
   it, open Sticker Port. XCTest on iOS 17+ only runs over USB; the cable also keeps it charged. On that Pi:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/PoRiFiRo123/sticker-port/main/pi/imessage.sh | bash -s setup   # usbmuxd, tools, USB pairing, disk image
   curl -fsSL https://raw.githubusercontent.com/PoRiFiRo123/sticker-port/main/pi/imessage.sh | bash -s probe   # one sticker: finds the viewer that shows Add Sticker
   curl -fsSL https://raw.githubusercontent.com/PoRiFiRo123/sticker-port/main/pi/imessage.sh | bash -s start   # all of them, in the background (~5 s each)
   ```
   `status`, `stop`, `log`, `retry` (the ones that didn't go in). It resumes where it stopped.
   If WebDriverAgent won't start, the message says what the iPhone's own log said about it; `diagnose` starts it once
   and shows those lines (copies in `~/.sticker-port/diag-<time>/`).
4. When it's done, delete Sticker Port and WebDriverAgent. The stickers stay in the drawer and sync through iCloud.

Animated stickers go in as stills (iOS only animates stickers made from Live Photos). You can also go through them by
hand: Packs › iPhone sticker drawer › Open. Tools for the Pi (WDA.ipa, idevice-tools) come from the `pi-tools`
pre-release, built by `.github/workflows/pi-tools.yml` (versions in `pi/versions.env`).

## Limits

- Apps can't add favourites in WhatsApp; that's done by hand (tap a sticker › Add to Favourites).
- WhatsApp doesn't tell the app whether you tapped Add, so a pack counts as added once it's handed over.
  Pack › ⋯ › Mark as not added undoes it.

## Build

`apple/` is a SwiftUI app generated with XcodeGen (`cd apple && xcodegen generate`). CI (`.github/workflows/app.yml`) builds
the unsigned `.ipa`, runs the unit tests and publishes a Release on `main`. Packages: ZIPFoundation (reading the zip),
SDWebImageWebPCoder (libwebp, for encoding WebP).
