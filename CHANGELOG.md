# Changelog

## 1.0 (13 Dec 2026)
- First version: pick a zip (or Open in from Drive/Files), dedupe, fix stickers to WhatsApp's rules, packs of 30,
  "Add next pack" to WhatsApp, pack pages, import report, settings (theme, accent, pack name, publisher, emoji).
- Sent note now sits in a glass capsule so it reads over the grid.
- Grey grouped background behind every screen, so cards stand out in light mode.

## 1.1 (14 Dec 2026)
- iPhone sticker drawer: Packs › iPhone sticker drawer. Each sticker is rendered so iOS's Add Sticker lifts it whole
  (die-cut border joins captions and figures, flat background, centred), in a full-screen viewer with Apple's subject
  lifting or Quick Look. Deep link stickerport://lift?i=<n>&mode=va|ql.
- pi/imessage.py + pi-tools workflow: the Pi adds every sticker through WebDriverAgent over USB (setup, probe,
  start/stop/status, retry), resumable, with Telegram/Discord messages from pi-sideload's settings.
- Two Pis: install-wda / install-app on Frame (Apple ID, Wi-Fi); setup/probe/start on any 64-bit Pi with the cable.
  idevice-tools now built on Ubuntu 22.04 (glibc 2.35) so it runs on Raspberry Pi OS Bookworm too; setup checks the OS.

## 1.2 (14 Dec 2026)
- WhatsApp in bulk: "Add all" sends the next pack each time you're back from WhatsApp (Stop ends it), and
  stickerport://whatsapp?pack=<n> lets the Pi do every pack (pi/imessage.py whatsapp: Allow Paste + Add to WhatsApp).

## Pi tools (14 Dec 2026)
- WDA.ipa keeps libXCTestSwiftSupport.dylib and Testing.framework (only Xcode's XC*.framework copies are removed):
  WebDriverAgent's test bundle links libXCTestSwiftSupport, and without it iOS can't load the test bundle
  ("failed to bootstrap", NSError 103). Its search paths put the disk image's usr/lib first, so the phone's copy wins.
- pi/imessage.py reads the iPhone's log while WebDriverAgent starts; when iOS refuses it, the error says what the
  iPhone said (library not loaded, code signature…) instead of a guess. New `diagnose` command.
- Never stops without a reason: iPhone not on USB / locked / not trusting the Pi / WebDriverAgent missing each get a
  plain message, and anything else the background job hits is shown by `whatsapp`/`start`.
- Log lines are ranked (what went wrong > errors > context such as "Bootstrap success!" or the profile check), so a
  routine "Sending <profile>…" line is no longer taken for the reason. WebDriverAgent gets one more try after 20 s
  (iOS may still be checking a freshly installed copy with Apple). `diagnose` also reads a new crash report, if any.
- install-wda signs WebDriverAgent's test bundle with the runner's own profile (pi-sideload `--extensions reuse`).
  Registered as an app of its own, its profile never reached the iPhone (it isn't an app extension) and iOS refused
  the bundle: amfid "No matching profile found" (-413), "code signature invalid", "failed to bootstrap" 103.
  WebDriverAgent now takes 1 app slot, not 2. The iPhone's log is decoded (’ instead of \M-b\M^@\M^Y).
- probe tries the first 4 stickers (STICKER_PROBE) in both viewers and says what came up after each touch and hold;
  the run uses the viewer that worked and tries the other one when a sticker doesn't go in (STICKER_FALLBACK=0 turns
  that off). Seen on the iPhone: in Quick Look, a sticker that is mostly words gets Live Text (Copy, Select All,
  Look Up) instead of Add Sticker; Sticker Port's own viewer doesn't look for text.
