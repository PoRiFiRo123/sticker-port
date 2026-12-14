# Sticker Port — project context

An iPhone app (SwiftUI, `apple/`) that takes a zip of Android WhatsApp stickers and sends them to WhatsApp on iPhone as packs.
Load the `sticker-port-dev` skill (`.claude/skills/sticker-port-dev/SKILL.md`) before changing anything.

## Layout
- `apple/App/WebPInfo.swift` — reads size/animation/frame durations from WebP headers; `Rules` = WhatsApp's limits.
- `apple/App/Importer.swift` — the pipeline: zip entries → dedupe (SHA-256) → keep / re-encode / make still → stickers/<hash>.webp.
- `apple/App/Models.swift` — Sticker, Pack, ImportReport, Library; `Packer` splits into packs of 3–30.
- `apple/App/WhatsApp.swift` — the pasteboard + `whatsapp://stickerPack` hand-off (as in WhatsApp's official iOS sample).
- `apple/App/Store.swift` — state, persistence (Application Support/Stickers/library.json), import job, sending.
- Views: `StickersApp.swift` (root, tabs, file picker, Open in), `PacksViews.swift`, `SettingsView.swift`, `Thumbnail.swift`.
- `apple/App/LiftRender.swift` + `LiftView.swift` — the iPhone sticker drawer route: each sticker rendered so iOS's
  Add Sticker lifts it whole, shown full screen with VisionKit subject lifting ("va") or Quick Look ("ql");
  deep link `stickerport://lift?i=<n>&mode=va|ql` (accessibility ids sp-state "ready <n>", sp-index "<n+1> of <total>",
  sp-image, sp-next/back/close).
- WhatsApp in bulk: "Add all" (`Store.chain`: on return from WhatsApp the next pack is sent), and the deep link
  `stickerport://whatsapp?pack=<n>` (0-based) which the Pi's `whatsapp` command drives; `sp-packs` = "<sent> of <total> packs…".
- `pi/imessage.py` — `install-wda`/`install-app` run on Frame (pi-sideload signs with the Apple ID, Wi-Fi install);
  the rest runs on whichever 64-bit Pi has the USB cable (the user uses their second Pi 4, not wall-mounted Frame):
  idevice-tools installs the developer disk image, starts WebDriverAgent with a localhost bridge, then per sticker
  opens the deep link, touches and holds sp-image and taps "Add Sticker".
  State in ~/.sticker-port/state.json. `.github/workflows/pi-tools.yml` builds WDA.ipa + idevice-tools → `pi-tools` release.
- `apple/App/Demo.swift` — made-up stickers for CI screenshots (`-StickersDemo YES -StickersState empty|importing|ready`).

## Rules
- Look: same as Room Lights / Frame / Paisa Pulse — system grouped surfaces, Liquid Glass only for floating controls
  (behind `#available(iOS 26.0, *)`), one accent (default green), system tab bar.
- **No extensions** (one free Apple ID app slot). Ask before adding one. WebDriverAgent takes 1 more slot, only while
  the Pi adds stickers (install-wda signs its test bundle with the runner's profile, `--extensions reuse`: with an App
  ID of its own iOS refuses it, "No matching profile found").
- Keep the sp-* accessibility ids and the deep link stable: pi/imessage.py depends on them.
- Pack identifiers (`tech.nishitrk.stickers.s<N>` / `.a<N>`) must never change: WhatsApp uses them to update packs.
- No Swift compiler in Claude's environment: push and read the CI run (REST: `gh api repos/PoRiFiRo123/sticker-port/actions/runs`).
