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
- `apple/App/Demo.swift` — made-up stickers for CI screenshots (`-StickersDemo YES -StickersState empty|importing|ready`).

## Rules
- Look: same as Room Lights / Frame / Paisa Pulse — system grouped surfaces, Liquid Glass only for floating controls
  (behind `#available(iOS 26.0, *)`), one accent (default green), system tab bar.
- **No extensions** (one free Apple ID app slot). Ask before adding one.
- Pack identifiers (`tech.nishitrk.stickers.s<N>` / `.a<N>`) must never change: WhatsApp uses them to update packs.
- No Swift compiler in Claude's environment: push and read the CI run (REST: `gh api repos/PoRiFiRo123/sticker-port/actions/runs`).
