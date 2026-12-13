---
name: sticker-port-dev
description: How to change, test, build and ship Sticker Port (the iPhone app that moves Android WhatsApp stickers to WhatsApp on iPhone). Use for ANY work in this repo.
---

# Sticker Port dev

Read `CLAUDE.md` first.

## Loop
- No Swift toolchain locally: change code, push to a `claude/**` branch or `main`, read the run.
  Failures: `gh api repos/PoRiFiRo123/sticker-port/actions/runs?per_page=1`, then the job log
  (`gh api repos/PoRiFiRo123/sticker-port/actions/jobs/<id>/logs`).
- Logic goes where tests can reach it: `WebPInfo`, `Rules`, `Packer`, `Importer.convert`, `WhatsApp.json` all have tests in
  `apple/Tests/StickerTests.swift`. Add a test with every rule change.
- Screenshots: `[shots]` in the commit message; read them from the `ci-screenshots` branch
  (`gh api repos/PoRiFiRo123/sticker-port/contents/ios-packs.png?ref=ci-screenshots -q .download_url`).
- A line in `CHANGELOG.md` per change.

## WhatsApp's rules (Rules in WebPInfo.swift)
- Sticker: WebP, exactly 512×512. Still ≤ 100 KB; animated ≤ 500 KB, every frame ≥ 8 ms, total ≤ 10 s.
- Pack: 3–30 stickers, all still or all animated. Tray icon: 96×96 PNG ≤ 50 KB. Name/publisher ≤ 128 chars.
- One emoji per sticker is sent (Settings › Emoji).

## Easy to get wrong
- Swift: no tuple patterns in `if let`/`guard let`; keep `.glassEffect` behind `#available(iOS 26.0, *)`.
- The zip can be hundreds of MB: never unzip to disk or load it whole; extract entries one at a time inside `autoreleasepool`.
- Re-sending an existing identifier updates that pack in WhatsApp; bump `Pack.version` whenever its stickers change.
