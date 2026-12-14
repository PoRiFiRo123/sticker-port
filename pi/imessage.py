#!/usr/bin/env python3
"""Adds every Sticker Port sticker to the iPhone's own sticker drawer (Messages, the emoji keyboard, Markup).

iOS gives apps no way to add stickers there. The only way in is "Add Sticker", which appears when you touch and hold
the subject of a picture. So this does what Apple's UI tests do: WebDriverAgent (Appium's XCTest runner, signed by
pi-sideload with your free Apple ID) runs on the iPhone, and this script asks it, sticker by sticker, to open
stickerport://lift?i=<n> in Sticker Port, touch and hold the picture, and tap Add Sticker.

Two Pis can share the work: the one with pi-sideload (Frame) signs and installs the apps over Wi-Fi, and any 64-bit Pi
with a cable to the iPhone does the tapping.

  On Frame (pi-sideload, your Apple ID; the iPhone on the Wi-Fi, unlocked):
    python3 imessage.py install-wda   signs WebDriverAgent and installs it over Wi-Fi (install-app: Sticker Port)

  On the Pi with the cable:
    python3 imessage.py setup     installs what's needed: usbmuxd, idevice-tools, USB pairing, the developer disk image
                                  (and WebDriverAgent, if this Pi has pi-sideload)
    python3 imessage.py probe     tries one sticker, works out which viewer shows Add Sticker, saves what it saw
    python3 imessage.py start     adds them all in the background (resumes where it stopped)
    python3 imessage.py status    how far it's got        stop    stops after the current sticker
    python3 imessage.py run       same as start, in the foreground        log    the last lines of the log
    python3 imessage.py retry     tries the ones that didn't go in again (retry ql: in the Quick Look viewer instead)
    python3 imessage.py diagnose  starts WebDriverAgent once and shows what the iPhone's log says about it
    python3 imessage.py whatsapp  adds every pack to WhatsApp (opens each, taps Add to WhatsApp), in the background
                                  (whatsapp retry: the packs that didn't go in; run-whatsapp: in the foreground)

Needs: the iPhone plugged into the Pi with a data cable (XCTest on iOS 17+ only runs over USB) and unlocked, with
Sticker Port open and the stickers imported; 2 free app slots (Sticker Port and WebDriverAgent); a 64-bit Pi OS
(Bookworm or newer). Only Python's standard library. Files live in ~/.sticker-port. For Telegram/Discord messages on a
Pi without pi-sideload, copy Frame's ~/.pi-sideload/config.json to ~/.sticker-port/notify.json.
"""
import json
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

HOME = os.path.expanduser("~")
DIR = os.environ.get("STICKER_PORT_DIR", os.path.join(HOME, ".sticker-port"))
BIN = os.path.join(DIR, "bin", "idevice-tools")
DDI = os.path.join(DIR, "ddi")
STATE = os.path.join(DIR, "state.json")
LOG = os.path.join(DIR, "run.log")
PID = os.path.join(DIR, "run.pid")
STOP = os.path.join(DIR, "stop")
PS_DIR = os.path.join(HOME, ".pi-sideload")
PS_BIN = os.path.join(PS_DIR, "bin", "pi-sideload")

REPO = "PoRiFiRo123/sticker-port"
TOOLS_URL = f"https://github.com/{REPO}/releases/download/pi-tools"
APP_URL = f"https://github.com/{REPO}/releases/latest/download/Stickers.ipa"
DDI_PATH = "doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Cryptex"
DDI_FILES = ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache", "Image.dmg.cryptex_info", "Image.dmg.root_hash"]
WDA_PREFIX = "tech.nishitrk.wda.xctrunner"       # pi-sideload makes it tech.nishitrk.wda.xctrunner.<TEAMID>
APP_PREFIX = "tech.nishitrk.stickers"
ADD_LABELS = [s.strip() for s in os.environ.get("STICKER_ADD_LABEL", "Add Sticker").split("|") if s.strip()]
WA_BUNDLE = "net.whatsapp.WhatsApp"
WA_LABELS = [s.strip() for s in os.environ.get("STICKER_WA_LABEL", "Add to WhatsApp").split("|") if s.strip()]

CLI = os.environ.get("STICKER_CLI") or f"python3 {os.path.abspath(__file__)}"
TRUST_HELP = ("On the iPhone: Settings › General › VPN & Device Management › under Developer App tap your Apple ID › "
              "Trust (and Verify App if it's there). Also Settings › Developer › Enable UI Automation must be on. "
              "Then run the same command again.")
HOLD = float(os.environ.get("STICKER_HOLD", "1.2"))      # seconds to touch and hold
FALLBACK = os.environ.get("STICKER_FALLBACK", "1") != "0"  # a sticker that doesn't go in: try the other viewer once
AFTER = float(os.environ.get("STICKER_AFTER", "1.0"))    # wait after Add Sticker before the next one


# ---------------------------------------------------------------- small helpers

def log(msg):
    line = f"{time.strftime('%Y-%m-%d %H:%M:%S')} {msg}"
    if sys.stdout.isatty() or os.environ.get("STICKER_ECHO"):
        print(line, flush=True)
    os.makedirs(DIR, exist_ok=True)
    with open(LOG, "a") as f:
        f.write(line + "\n")


def say(msg):
    print(f"\n\033[1m{msg}\033[0m", flush=True)


def load_state():
    try:
        with open(STATE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save_state(state):
    os.makedirs(DIR, exist_ok=True)
    tmp = STATE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f, indent=1)
    os.replace(tmp, STATE)


def notify(text):
    """Telegram / Discord, with pi-sideload's settings (~/.pi-sideload/config.json, or a copy in ~/.sticker-port/notify.json)."""
    cfg = None
    for path in (os.path.join(PS_DIR, "config.json"), os.path.join(DIR, "notify.json")):
        try:
            with open(path) as f:
                cfg = json.load(f)
            break
        except (OSError, ValueError):
            continue
    if not cfg:
        return
    try:
        if cfg.get("telegram_bot_token") and cfg.get("telegram_chat_id"):
            body = urllib.parse.urlencode({"chat_id": cfg["telegram_chat_id"], "text": text}).encode()
            urllib.request.urlopen(f"https://api.telegram.org/bot{cfg['telegram_bot_token']}/sendMessage", body, timeout=20)
        if cfg.get("discord_webhook"):
            req = urllib.request.Request(cfg["discord_webhook"].strip(), json.dumps({"content": text}).encode(),
                                         {"Content-Type": "application/json", "User-Agent": "sticker-port"})
            urllib.request.urlopen(req, timeout=20)
    except Exception as e:  # noqa: BLE001 - a failed message mustn't stop the run
        log(f"message not sent: {e}")


def download(url, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": "sticker-port"})
    with urllib.request.urlopen(req, timeout=300) as r, open(path + ".part", "wb") as f:
        shutil.copyfileobj(r, f)
    os.replace(path + ".part", path)


def tools(*args, timeout=180):
    """Runs idevice-tools (first USB iPhone) and returns (ok, combined output)."""
    try:
        p = subprocess.run([BIN, *args], capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return False, f"timed out after {timeout}s"
    out = (p.stdout + ("\n" + p.stderr if p.stderr.strip() else "")).strip()
    return p.returncode == 0 and "panicked" not in out, out


def tools_live(*args, timeout=300, quiet=False):
    """Runs idevice-tools and shows its output as it comes (indented); returns (ok, output)."""
    p = subprocess.Popen([BIN, *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1,
                         stdin=subprocess.DEVNULL, start_new_session=True)
    lines = []

    def pump():
        for line in p.stdout:
            lines.append(line.rstrip())
            if not quiet:
                print("    " + line.rstrip()[:220], flush=True)

    t = threading.Thread(target=pump, daemon=True)
    t.start()
    try:
        p.wait(timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGTERM)
        except OSError:
            pass
        t.join(2)
        return False, "\n".join(lines) + f"\n(no answer after {timeout} s)"
    t.join(2)
    out = "\n".join(lines)
    return p.returncode == 0 and "panicked" not in out, out


def reachable(host, port=80, timeout=10):
    import socket
    try:
        socket.create_connection((host, port), timeout).close()
        return True
    except OSError:
        return False


TOOLS_SAID = ""     # what idevice-tools said when it last couldn't list the apps


def installed_apps():
    global TOOLS_SAID
    ok, out = tools("instproxy", "lookup", timeout=60)
    apps = [l.strip() for l in out.splitlines() if re.match(r"^[\w-]+(\.[\w-]+)+$", l.strip())] if ok else []
    if not apps:                 # a phone with Sticker Port on it always has some; none means it didn't answer
        TOOLS_SAID = out
        return None
    return apps


def usb_trouble(said):
    """Why the Pi couldn't talk to the iPhone over USB, in plain words, from what idevice-tools said."""
    first = next((l.strip() for l in said.splitlines() if l.strip()), "no answer")[:160]
    if re.search(r"usbmu?xd|Connection refused|No such file or directory", said, re.I):
        return "usbmuxd isn't running on this Pi. Run setup, then this again."
    if re.search(r"locked|PasswordProtected", said, re.I):
        return "The iPhone is locked. Unlock it, then run this again."
    if re.search(r"pair|trust|InvalidHostID", said, re.I):
        return "The iPhone doesn't trust this Pi right now. Unlock it, tap Trust if it asks, run setup, then this again."
    if re.search(r"No devices|device not found|not found", said, re.I):
        return ("The Pi doesn't see the iPhone over USB. Check the cable (a data cable, in the Pi's USB port) and "
                "unlock the iPhone, then run this again.")
    if re.search(r"timed out", said, re.I):
        return "The iPhone didn't answer over USB. Unplug and replug the cable, unlock the iPhone, run this again."
    return f"The Pi couldn't talk to the iPhone over USB ({first}). Unlock it, check the cable, run this again."


def need_wda():
    """WebDriverAgent's ID on the iPhone, or WDAError with why not (the background job logs it for start/status)."""
    apps = installed_apps()
    if apps is None:
        raise WDAError(usb_trouble(TOOLS_SAID))
    runner = next((a for a in apps if a == WDA_PREFIX or a.startswith(WDA_PREFIX + ".")), None)
    if not runner:
        raise WDAError("WebDriverAgent isn't on the iPhone. Install it from Frame (iPhone unlocked, same Wi-Fi): "
                       f"curl -fsSL https://raw.githubusercontent.com/{REPO}/main/pi/imessage.sh | bash -s install-wda")
    return runner


def find_app(prefix):
    apps = installed_apps() or []
    return next((a for a in apps if a == prefix or a.startswith(prefix + ".")), None)


# ---------------------------------------------------------------- setup

def check_os():
    """idevice-tools is built for 64-bit Linux on ARM with glibc 2.35+ (Raspberry Pi OS Bookworm or newer)."""
    import struct
    if os.environ.get("STICKER_SKIP_OS_CHECK"):          # tests on a non-Pi machine
        return "check skipped"
    if os.uname().machine not in ("aarch64", "arm64") or struct.calcsize("P") != 8 \
            or not os.path.exists("/lib/ld-linux-aarch64.so.1"):
        sys.exit("This Pi runs a 32-bit OS (or isn't ARM). Flash 'Raspberry Pi OS Lite (64-bit)' with Raspberry Pi "
                 "Imager, or tell Claude and it can build a 32-bit idevice-tools.")
    lib = os.confstr("CS_GNU_LIBC_VERSION") or ""          # "glibc 2.36"
    m = re.search(r"(\d+)\.(\d+)", lib)
    if m and (int(m.group(1)), int(m.group(2))) < (2, 35):
        sys.exit(f"This Pi's OS is too old ({lib}; needs 2.35+). Update to Raspberry Pi OS Bookworm or newer.")
    return lib


def setup(update=False):
    say("0/5 This Pi")
    print(f"{os.uname().nodename} · {os.uname().machine} · {check_os()}")

    say("1/5 usbmuxd (talks to the iPhone over USB)")
    if not shutil.which("usbmuxd") and not os.path.exists("/usr/sbin/usbmuxd"):
        if subprocess.run(["sudo", "apt-get", "install", "-y", "usbmuxd"]).returncode != 0:
            sys.exit("Couldn't install usbmuxd. Try: sudo apt-get update && sudo apt-get install -y usbmuxd")
    try:   # it normally starts when an iPhone is plugged in; start it in case the phone was already there
        subprocess.run(["sudo", "systemctl", "start", "usbmuxd"], capture_output=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        pass
    print("ok")

    say("2/5 idevice-tools")
    if update or not os.path.exists(BIN):
        download(f"{TOOLS_URL}/idevice-tools-linux-arm64", BIN)
        os.chmod(BIN, 0o755)
    print(BIN)

    say("3/5 The iPhone (plugged into this Pi, unlocked)")
    ok, out = tools("ideviceinfo", timeout=60)
    if not ok and re.search(r"pair|Pair|InvalidHostID|PasswordProtected", out):
        print("Not paired with this Pi yet. Unlock the iPhone and tap Trust (then enter the passcode).")
        ok, out = tools("pair", timeout=180)
        print(out[-400:])
        ok, out = tools("ideviceinfo", timeout=60)
    if not ok:
        sys.exit(f"Can't reach the iPhone over USB:\n{out[-800:]}\n\nUnplug the cable and plug it back in, unlock the "
                 "iPhone (tap Trust if it asks), then run setup again. A charge-only cable won't work.")
    info = dict(re.findall(r'"?(DeviceName|ProductVersion|ProductType)"?\s*[:=]\s*(?:String\()?"?([^"\n)]+)', out))
    info = {k: v.strip().rstrip(",") for k, v in info.items()}
    print(f"{info.get('DeviceName', 'iPhone')} · iOS {info.get('ProductVersion', '?')} · {info.get('ProductType', '?')}")

    say("4/5 Developer disk image (lets WebDriverAgent run; stays until the iPhone restarts)")
    install_ddi()

    say("5/5 Apps on the iPhone")
    apps = installed_apps()
    if apps is None:
        sys.exit(usb_trouble(TOOLS_SAID))
    app = find_app(APP_PREFIX)
    print(f"Sticker Port: {app or 'NOT INSTALLED'}")
    wda = find_app(WDA_PREFIX)
    if (not wda or update) and not os.path.exists(PS_BIN):
        print(f"WebDriverAgent: {wda or 'NOT INSTALLED'}")
        say("WebDriverAgent needs installing from Frame (it has your Apple ID). On Frame, with the iPhone on the Wi-Fi:")
        print(f"  curl -fsSL https://raw.githubusercontent.com/{REPO}/main/pi/imessage.sh | bash -s install-wda")
        print("Then run setup here again.")
        if not app:
            print("Sticker Port isn't on the iPhone either: install-app on Frame installs it.")
        return
    if not wda or update:
        ipa = os.path.join(DIR, "WDA.ipa")
        download(f"{TOOLS_URL}/WDA.ipa", ipa)
        print("Installing WebDriverAgent (signs it with your Apple ID; takes a minute)…")
        p = subprocess.run([PS_BIN, "install", ipa, "--usb", "--dir", PS_DIR, "--extensions", "reuse"],
                           capture_output=True, text=True, timeout=900, stdin=subprocess.DEVNULL)
        print((p.stdout + p.stderr).strip()[-1500:])
        if p.returncode != 0:
            sys.exit("WebDriverAgent didn't install. If it says the app limit is reached, delete an app you sideloaded "
                     "(say Lights) to free slots: Sticker Port + WebDriverAgent need 2.")
        wda = find_app(WDA_PREFIX)
    print(f"WebDriverAgent: {wda or 'NOT FOUND'}")
    if not app:
        print(f"\nInstall Sticker Port and import your zip first ({APP_URL}).")
        return
    say("Ready. Next: whatsapp (adds every pack to WhatsApp) or probe (the iMessage stickers).")


def install_ddi():
    for name in DDI_FILES:
        path = os.path.join(DDI, name)
        if os.path.exists(path) and os.path.getsize(path) > 200:
            continue
        print(f"downloading {name}")
        download(f"https://raw.githubusercontent.com/{DDI_PATH}/{name}", path)
        with open(path, "rb") as f:
            head = f.read(200)
        if head.startswith(b"version https://git-lfs"):       # big files are in Git LFS
            download(f"https://media.githubusercontent.com/media/{DDI_PATH}/{name}", path)
    link_ddi_payloads()

    print("  a) the iPhone's developer channel (over USB)…", flush=True)
    ok, out = tools_live("cryptexd", "list", timeout=90)
    if not ok:
        sys.exit("The iPhone's developer channel didn't answer. Keep the iPhone unlocked, check Settings › Privacy & "
                 "Security › Developer Mode is on, unplug and replug the cable, and run setup again.")
    if "com.apple.MobileAsset.DDI" in out:
        print("  already installed (it stays until the iPhone restarts)")
        return

    print("  b) Apple's signing server (gs.apple.com)…", flush=True)
    if not reachable("gs.apple.com", 80):
        sys.exit("This Pi can't reach gs.apple.com (Apple's signing server). Check its internet, then run setup again.")
    print("    reachable")

    print("  c) personalising and installing it (usually under a minute)…", flush=True)
    ok, out = tools_live("cryptexd", "install-ddi", DDI, timeout=300)
    if not ok and "already installed" not in out:
        hint = ("Apple's signing server didn't answer in time; run setup again in a few minutes."
                if "no answer after" in out else
                "Send Claude the lines above.")
        sys.exit(f"Couldn't install the developer disk image. {hint}")


def link_ddi_payloads():
    """cryptexd reads the payloads at the paths BuildManifest.plist names; point those at the downloaded files."""
    by_key = {"Cryptex1,GenericDmg": "Image.dmg", "Cryptex1,GenericTrustCache": "Image.dmg.trustcache",
              "Cryptex1,CryptexInfoPlist": "Image.dmg.cryptex_info", "Cryptex1,GenericVolume": "Image.dmg.root_hash"}
    try:
        with open(os.path.join(DDI, "BuildManifest.plist"), "rb") as f:
            manifest = plistlib.load(f)
    except (OSError, plistlib.InvalidFileException):
        return
    for identity in manifest.get("BuildIdentities", []):
        for key, local in by_key.items():
            rel = identity.get("Manifest", {}).get(key, {}).get("Info", {}).get("Path")
            if not rel:
                continue
            target = os.path.join(DDI, rel)
            if not os.path.exists(target):
                os.makedirs(os.path.dirname(target), exist_ok=True)
                os.symlink(os.path.join(DDI, local), target)


# ---------------------------------------------------------------- install from Frame (Wi-Fi)

def browse(service):
    """[(ip, port)] for an mDNS service (avahi-utils), IPv4 only. Same as pi-sideload's auto.py."""
    try:
        out = subprocess.run(["avahi-browse", "-rpt", service], capture_output=True, text=True, timeout=20).stdout
    except (OSError, subprocess.TimeoutExpired):
        return []
    found = []
    for line in out.splitlines():
        parts = line.split(";")
        if parts[0] == "=" and len(parts) > 8 and parts[2] == "IPv4":
            found.append((parts[7], int(parts[8])))
    return found


def install_over_wifi(what):
    """On the Pi with pi-sideload: sign WDA.ipa (or Stickers.ipa) with the Apple ID and install it over Wi-Fi."""
    if not os.path.exists(PS_BIN):
        sys.exit("This Pi doesn't have pi-sideload (~/.pi-sideload). Run this on Frame.")
    try:
        with open(os.path.join(PS_DIR, "config.json")) as f:
            cfg = json.load(f)
    except (OSError, ValueError):
        cfg = {}
    rp = browse("_remotepairing._tcp")
    host = cfg.get("iphone_host") or next((ip for ip, _ in browse("_apple-mobdev2._tcp")), None) or (rp[0][0] if rp else None)
    port = cfg.get("iphone_rp_port") or next((p for ip, p in rp if ip == host), None)
    if not host or not port:
        sys.exit("Can't find the iPhone on the Wi-Fi. Unlock it (same Wi-Fi as this Pi) and try again.")
    # WebDriverAgent's test bundle (PlugIns/*.xctest) is signed with the runner's own profile ("--extensions reuse"):
    # with an App ID and profile of its own, iOS never installs that profile (it isn't an app extension) and refuses
    # the bundle when it loads ("No matching profile found", WebDriverAgent "failed to bootstrap"). Uses 1 app slot.
    name, url = ("WebDriverAgent", f"{TOOLS_URL}/WDA.ipa") if what == "wda" else ("Sticker Port", APP_URL)
    ipa = os.path.join(DIR, "WDA.ipa" if what == "wda" else "Stickers.ipa")
    say(f"Installing {name} on the iPhone at {host} (signs it with your Apple ID; a minute or two)")
    download(url, ipa)
    waits = [int(x) for x in os.environ.get("STICKER_RETRY_WAITS", "90,240").split(",")]                     # Apple's sign-in server sometimes says 503 for a few minutes
    while True:
        p = subprocess.run([PS_BIN, "install", ipa, "--host", host, "--rp-port", str(port), "--dir", PS_DIR,
                            "--extensions", "reuse" if what == "wda" else "register"], capture_output=True,
                           text=True, timeout=900,
                           stdin=subprocess.DEVNULL)
        out = (p.stdout + p.stderr).strip()
        print(out[-1500:])
        if p.returncode == 0:
            break
        apple_busy = re.search(r"grandslam|gsa\.apple\.com|Service Temporarily Unavailable|\b50[23]\b", out)
        if apple_busy and waits:
            wait = waits.pop(0)
            say(f"Apple's sign-in server is busy (that's on Apple's side). Trying again in {round(wait / 60, 1):g} min…")
            time.sleep(wait)
            continue
        sys.exit(f"{name} didn't install: {install_hint(out)}")
    say(f"{name} is on the iPhone." + (" Now, on the Pi with the cable: setup (first time only), then whatsapp."
                                        if what == "wda" else ""))
    if what == "wda":
        print("Its icon closes straight away if you tap it. That's normal: it's a test runner, and only the Pi can start it.")


def install_hint(out):
    """One plain line for the usual ways a pi-sideload install fails."""
    if re.search(r"grandslam|gsa\.apple\.com|Service Temporarily Unavailable|\b50[23]\b", out):
        return "Apple's sign-in server isn't answering (on Apple's side). Try again in 15-30 minutes."
    if re.search(r"2FA|two.factor|verification code|SecondaryAuth", out, re.I):
        return "Apple wants the 2-step code again. Run ~/.pi-sideload/bin/pi-sideload login once, then retry."
    if re.search(r"maximum|limit|too many|3 apps|MaxApp", out, re.I):
        return ("the free-account app limit is reached. Delete an app you sideloaded (say Lights): "
                "Sticker Port + WebDriverAgent need 2 slots.")
    if re.search(r"not found|connect|tunnel|timed? ?out", out, re.I):
        return "couldn't reach the iPhone. Keep it unlocked on the same Wi-Fi and try again."
    return "see the messages above."


# ---------------------------------------------------------------- WebDriverAgent

class WDAError(Exception):
    pass


LOG_ENTRY = re.compile(r"^\w{3}\s+\d+\s+(\d\d:\d\d:\d\d)\s+.*?\s(\S+?)\[\d+\]\s*<(\w+)>:\s?(.*)$")
OURS_PROC = re.compile(r"WebDriverAgent|XCTRunner|testmanagerd", re.I)
OURS_MSG = re.compile(r"WebDriverAgent|XCTRunner|\.xctest|nishitrk\.wda|xctrunner", re.I)
TRUST_WORDS = (r"untrusted|not trusted|explicitly trusted|profile (has not|is not|isn.t|was not|could not|expired|invalid)|"
               r"no (valid )?provisioning profile|could(n.t| not) be verified|unable to verify|verification failed|"
               r"not verified|MISValidate\w* fail|0xe80080")
DECISIVE = re.compile(r"No matching profile|AppleMobileFileIntegrityError|Library not loaded|Symbol not found|"
                      r"not valid for use in process|code ?signature (is )?(invalid|failed|not valid)|"
                      r"invalid code ?signature|" + TRUST_WORDS, re.I)
STRONG = re.compile(r"couldn.t be loaded|Failed to load|dlopen|no suitable image|denied|bootstrap failed|"
                    r"failed to bootstrap|launch(ing)? failed|failed to launch|\bcrashed\b|SIGKILL|abort\(\)|"
                    r"Error Domain=", re.I)
CONTEXT = re.compile(r"\bsuccess|^Sending \S+ - ", re.I)      # e.g. "Bootstrap success!", "Sending <profile> - …"
VERIFY_HELP = ("On the iPhone (it needs internet): Settings › General › VPN & Device Management › your Apple ID: "
               "WebDriverAgent should say Verified; if not, tap Verify App. Then run this again.")


VIS = re.compile(r"\\M-(.)|\\M\^(.)|\\\^(.)")


def unvis(text):
    """syslog_relay writes non-ASCII bytes vis(3)-style (’ comes out as \\M-b\\M^@\\M^Y); turn them back into text."""
    if not text.isascii() or ("\\M" not in text and "\\^" not in text):
        return text
    raw = VIS.sub(lambda m: chr(0x80 | ord(m[1])) if m[1] else chr(0x80 | (ord(m[2]) ^ 0x40)) if m[2]
                  else chr(ord(m[3]) ^ 0x40), text)
    try:
        return raw.encode("latin-1").decode("utf-8")
    except (UnicodeEncodeError, UnicodeDecodeError):
        return text


def phone_log_entries(path):
    """The iPhone's log as written by idevice-tools syslog_relay: (time, process, level, message), wrapped lines joined."""
    entries = []
    try:
        text = open(path, errors="replace").read()
    except OSError:
        return entries
    for line in text.replace("\x00", "").splitlines():
        line = unvis(line)
        m = LOG_ENTRY.match(line.strip())
        if m:
            entries.append(list(m.groups()))
        elif entries and line.strip():
            entries[-1][3] += " " + line.strip()
    return [tuple(e) for e in entries]


def short_paths(text):
    return re.sub(r"(file://)?/(private/)?var/containers/Bundle/Application/[0-9A-Fa-f-]+/", "…/", text)


def wda_reasons(entries):
    """The iPhone's log lines about WebDriverAgent, in time order, each once: (score, time, process, message).
    4 = says exactly what went wrong, 3 = a failure, 2 = an error from WebDriverAgent or testmanagerd, 1 = context."""
    found, seen = [], set()
    for t, proc, level, msg in entries:
        if not (OURS_PROC.search(proc) or OURS_MSG.search(msg)):
            continue
        msg = short_paths(" ".join(msg.split()))
        score = (1 if CONTEXT.search(msg) else 4 if DECISIVE.search(msg) else 3 if STRONG.search(msg)
                 else 2 if level in ("Error", "Fault") else 1)
        key = re.sub(r"[0-9A-Fa-f-]{8,}|\d+", "#", msg)[:200]
        if key not in seen:
            seen.add(key)
            found.append((score, t, proc.split("(")[0], msg))
    return found


def telling(reasons, n=8, context=False):
    """The n most telling lines, back in time order (with context: also lines like "Bootstrap success!")."""
    keep = sorted(sorted(reasons, key=lambda r: -r[0])[:n], key=lambda r: r[1])
    return keep if context else [r for r in keep if r[0] >= 2] or keep


def gist(msg, n=300):
    """The telling part of a long log message (dlopen's reason sits at the end)."""
    m = re.search(r"Library not loaded|Symbol not found|code ?signature|not valid for use|Reason:", msg)
    return ("…" + msg[m.start():m.start() + n]) if m and m.start() > 60 else msg[:n]


def crash_names():
    """Crash reports on the iPhone (after moving new ones where they can be read)."""
    tools("crash_logs", "flush", timeout=60)
    ok, out = tools("crash_logs", "list", timeout=60)
    return set(re.findall(r'"([^"]+\.ips)"', out)) if ok else set()


def crash_summary(path):
    """Why a process died, from its .ips crash report (a JSON header line, then a JSON body)."""
    try:
        text = open(path, errors="replace").read()
        body = json.loads(text[text.index("\n") + 1:])
    except (OSError, ValueError):
        return ""
    exc, term = body.get("exception") or {}, body.get("termination") or {}
    parts = [f"{exc.get('type', '')} {exc.get('signal', '')}".strip(),
             f"{term.get('namespace', '')} {term.get('indicator', '')}".strip()]
    parts += [str(x) for x in (term.get("reasons") or term.get("details") or [])][:3]
    parts += [f"{k}: {' '.join(map(str, v))[:150]}" for k, v in list((body.get("asi") or {}).items())[:2]]
    return short_paths(" | ".join(" ".join(p.split()) for p in parts if p))[:700]


def explain_wda_failure(said, reasons):
    """One line for the user: what went wrong and what to do."""
    said = re.sub(r"\s*\(untrusted developer certificate[^)]*\)?|\[XCTest\]\s*", "", said.split("Error:")[-1]).strip()[:160]
    also = f" (WebDriverAgent: {said})" if said else ""
    top = max((r[0] for r in reasons), default=0)
    best = next((r for r in reasons if r[0] == top), None) if top >= 2 else None
    lib = re.search(r"(Library not loaded|Symbol not found): (\S+)", " ".join(r[3] for r in reasons))
    if lib:
        return (f"iOS couldn't load WebDriverAgent's test code: {lib.group(1)}: {lib.group(2).rstrip('.,')}. That's the "
                f"WebDriverAgent build, not your iPhone settings.")
    if re.search(r"No matching profile|AppleMobileFileIntegrityError Code=-413", " ".join(r[3] for r in reasons)):
        return ("iOS refused WebDriverAgent's test code: no matching provisioning profile (it was signed as an app of "
                "its own). Install WebDriverAgent again from Frame; it's now signed with the runner's profile: "
                f"curl -fsSL https://raw.githubusercontent.com/{REPO}/main/pi/imessage.sh | bash -s install-wda")
    if best and re.search(TRUST_WORDS, best[3], re.I):
        return f"iOS won't run this copy of WebDriverAgent yet. iPhone says: {gist(best[3], 220)}. {VERIFY_HELP}"
    if best:
        return f"iOS wouldn't start WebDriverAgent. iPhone says: {gist(best[3], 260)}{also}"
    if said:
        return f"iOS wouldn't start WebDriverAgent ({said}). Nothing telling in the iPhone's log. Run: {CLI} diagnose"
    return ("WebDriverAgent didn't start. Keep the iPhone unlocked; check Settings › Developer › Enable UI Automation "
            "is on.")


class Bridge:
    """idevice-tools xctest --bridge: starts WebDriverAgent on the iPhone and forwards its HTTP port to localhost."""

    def __init__(self, runner):
        self.runner, self.proc, self.url = runner, None, None
        self.relay, self.phone_log, self.lines = None, os.path.join(DIR, "wda-start.log"), []

    def _record_phone_log(self):
        """The iPhone's log while WebDriverAgent starts: when iOS refuses it, the reason is only in there."""
        os.makedirs(DIR, exist_ok=True)
        try:
            out = open(self.phone_log, "w")
            self.relay = subprocess.Popen([BIN, "syslog_relay"], stdout=out, stderr=subprocess.STDOUT,
                                          stdin=subprocess.DEVNULL, start_new_session=True)
            out.close()
            time.sleep(1)
        except OSError:
            self.relay = None

    def _stop_phone_log(self):
        if self.relay and self.relay.poll() is None:
            try:
                os.killpg(self.relay.pid, signal.SIGTERM)
                self.relay.wait(5)
            except (OSError, subprocess.TimeoutExpired):
                self.relay.kill()
        self.relay = None

    def start(self, timeout=150):
        self.stop()
        self._record_phone_log()
        log(f"starting WebDriverAgent ({self.runner})")
        self.proc = subprocess.Popen([BIN, "xctest", "--bridge", "--wda-timeout", "120", self.runner],
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1,
                                     stdin=subprocess.DEVNULL, start_new_session=True)
        found = threading.Event()
        self.lines = []

        def pump():
            for line in self.proc.stdout:
                line = line.rstrip()
                self.lines.append(line)
                m = re.search(r"WDA URL:\s*(\S+)", line)
                if m:
                    self.url = m.group(1).rstrip("/")
                    found.set()
                if line and ("error" in line.lower() or "WDA" in line or "XCTest" in line):
                    log(f"  wda: {line[:400]}")
                if "failed to bootstrap" in line or "Error:" in line:
                    found.set()
            found.set()

        threading.Thread(target=pump, daemon=True).start()
        found.wait(timeout)
        if not self.url:
            time.sleep(3)                                   # the iPhone's last log lines
            self.stop()
            self._stop_phone_log()
            said = next((l for l in self.lines if "Bootstrap FAILED" in l), "") or \
                next((l for l in self.lines if "Error" in l or "error" in l), "")
            reasons = wda_reasons(phone_log_entries(self.phone_log))
            for _, t, proc, msg in telling(reasons):
                log(f"  iphone: {t} {proc}: {gist(msg, 220)}")
            raise WDAError(" ".join(explain_wda_failure(said, reasons).split()))
        self._stop_phone_log()
        try:
            os.remove(self.phone_log)
        except OSError:
            pass
        log(f"WebDriverAgent at {self.url}")
        return self.url

    def stop(self):
        if self.proc and self.proc.poll() is None:
            try:
                os.killpg(self.proc.pid, signal.SIGTERM)
                self.proc.wait(10)
            except (OSError, subprocess.TimeoutExpired):
                self.proc.kill()
        self.proc, self.url = None, None


class WDA:
    W3C_ELEMENT = "element-6066-11e4-a52e-4f735466cecf"

    def __init__(self, url):
        self.base, self.sid = url, None

    def call(self, method, path, body=None, timeout=30):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, method=method,
                                     headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            try:
                return json.load(e)
            except ValueError:
                raise WDAError(f"{method} {path}: HTTP {e.code}") from e
        except (urllib.error.URLError, OSError, ValueError) as e:
            raise WDAError(f"{method} {path}: {e}") from e

    def s(self, path):
        return f"/session/{self.sid}{path}"

    def start_session(self):
        r = self.call("POST", "/session", {"capabilities": {"alwaysMatch": {"shouldWaitForQuiescence": False}}}, timeout=90)
        self.sid = r.get("sessionId") or (r.get("value") or {}).get("sessionId")
        if not self.sid:
            raise WDAError(f"no session: {str(r)[:300]}")
        self.call("POST", self.s("/appium/settings"), {"settings": {
            "waitForIdleTimeout": 0, "animationCoolOffTimeout": 0, "snapshotMaxDepth": 60}})
        size = self.call("GET", self.s("/window/size")).get("value") or {}
        self.width, self.height = size.get("width", 390), size.get("height", 844)

    def open_url(self, url):
        self.call("POST", self.s("/url"), {"url": url})

    def find(self, using, value):
        v = self.call("POST", self.s("/element"), {"using": using, "value": value}).get("value") or {}
        return v.get("ELEMENT") or v.get(self.W3C_ELEMENT) if isinstance(v, dict) and "error" not in v else None

    def find_all(self, using, value):
        v = self.call("POST", self.s("/elements"), {"using": using, "value": value}).get("value") or []
        return [e.get("ELEMENT") or e.get(self.W3C_ELEMENT) for e in v if isinstance(e, dict)] if isinstance(v, list) else []

    def attr(self, el, name):
        return self.call("GET", self.s(f"/element/{el}/attribute/{name}")).get("value")

    def rect(self, el):
        return self.call("GET", self.s(f"/element/{el}/rect")).get("value") or {}

    def click(self, el):
        self.call("POST", self.s(f"/element/{el}/click"))

    def hold(self, x, y, secs):
        self.call("POST", self.s("/wda/touchAndHold"), {"x": x, "y": y, "duration": secs}, timeout=30 + secs)

    def tap(self, x, y):
        self.call("POST", self.s("/wda/tap"), {"x": x, "y": y})

    def accept_alert(self):
        """Taps the default button of a system alert, if one is up (say "Open in Stickers?")."""
        try:
            text = self.call("GET", self.s("/alert/text")).get("value")
            if isinstance(text, str) and text:
                log(f"alert: {text[:120]}")
                self.call("POST", self.s("/alert/accept"))
                return True
        except WDAError:
            pass
        return False

    def active_app(self):
        v = self.call("GET", "/wda/activeAppInfo").get("value") or {}
        return v.get("bundleId", "") if isinstance(v, dict) else ""

    def alert_text(self):
        try:
            v = self.call("GET", self.s("/alert/text")).get("value")
            return v if isinstance(v, str) else ""
        except WDAError:
            return ""

    def accept_alert_named(self, name):
        self.call("POST", self.s("/alert/accept"), {"name": name})

    def source(self):
        return self.call("GET", "/source?format=xml", timeout=60).get("value") or ""

    def screenshot(self, path):
        import base64
        png = self.call("GET", "/screenshot", timeout=60).get("value") or ""
        with open(path, "wb") as f:
            f.write(base64.b64decode(png))


# ---------------------------------------------------------------- one sticker

def add_predicate():
    return " OR ".join(f"label ==[c] '{l}' OR name ==[c] '{l}'" for l in ADD_LABELS)


def wait_state(wda, i, timeout):
    """sp-state in Sticker Port: 'ready <i>', 'nosubject <i>', 'error <i>' (or 'loading <i>')."""
    end = time.time() + timeout
    while time.time() < end:
        el = wda.find("accessibility id", "sp-state")
        if el:
            label = str(wda.attr(el, "label") or "")
            m = re.match(r"(\w+) (\d+)$", label.strip())
            if m and int(m.group(2)) == i and m.group(1) != "loading":
                return m.group(1)
        time.sleep(0.25)
    return None


def read_total(wda, timeout=8):
    """'<n> of <total>' at the top of the sticker viewer."""
    end = time.time() + timeout
    while time.time() < end:
        el = wda.find("accessibility id", "sp-index")
        m = re.search(r"of (\d+)", str(wda.attr(el, "label") or "")) if el else None
        if m:
            return int(m.group(1))
        time.sleep(0.3)
    return None


def press_point(wda, mode):
    if mode == "va":
        el = wda.find("accessibility id", "sp-image")
        if el:
            r = wda.rect(el)
            if r.get("width"):
                return r["x"] + r["width"] / 2, r["y"] + r["height"] / 2
    else:
        # Quick Look: the biggest image on screen
        best = None
        for el in wda.find_all("class name", "XCUIElementTypeImage")[:12]:
            r = wda.rect(el)
            area = r.get("width", 0) * r.get("height", 0)
            if area > 10000 and (not best or area > best[0]):
                best = (area, r)
        if best:
            r = best[1]
            return r["x"] + r["width"] / 2, r["y"] + r["height"] / 2
    return wda.width / 2, wda.height / 2


def wait_add_button(wda, timeout):
    end = time.time() + timeout
    while time.time() < end:
        el = wda.find("predicate string", add_predicate())
        if el:
            return el
        time.sleep(0.2)
    return None


def add_one(wda, i, mode):
    """Returns 'added', 'nosubject', 'nomenu', 'error' or 'timeout'."""
    wda.open_url(f"stickerport://lift?i={i}&mode={mode}")
    state = wait_state(wda, i, 8) if mode == "va" else None
    if mode == "va" and state is None:
        wda.accept_alert()            # "Open in Stickers?" if iOS asks
        state = wait_state(wda, i, 6)
    if mode == "ql":
        time.sleep(1.6)
        state = "ready"
    if state not in ("ready", "nosubject"):    # 'nosubject': iOS's quick check found none; touch and hold anyway
        return state or "timeout"
    x, y = press_point(wda, mode)
    wda.hold(x, y, HOLD)
    btn = wait_add_button(wda, 2.5)
    if not btn:
        wda.hold(x, y, HOLD + 0.8)
        btn = wait_add_button(wda, 3)
    if not btn:
        return "nosubject" if state == "nosubject" else "nomenu"
    wda.click(btn)
    time.sleep(AFTER)
    return "added"


# ---------------------------------------------------------------- probe

def ui_labels(xml):
    out = []
    try:
        root = ET.fromstring(xml)
    except ET.ParseError:
        return out
    for el in root.iter():
        t = el.get("type", "")
        label = el.get("label") or el.get("name") or ""
        if label and el.get("visible") == "true" and t.endswith(("Button", "MenuItem", "Cell", "StaticText")):
            out.append(f"{t.replace('XCUIElementType', '')}: {label}")
    return out


def connect():
    check_os()
    bridge = Bridge(need_wda())
    try:
        url = bridge.start()
    except WDAError as e:
        if re.search(r"Library not loaded|Symbol not found", str(e)):
            raise
        log("WebDriverAgent didn't start; trying once more in 20 s (iOS may still be checking it with Apple)")
        time.sleep(20)
        url = bridge.start()
    wda = WDA(url)
    wda.start_session()
    return bridge, wda


def probe_one(wda, i, mode, dump):
    """One sticker in one viewer, saying what happens at each step. Returns 'added' or why not."""
    wda.open_url(f"stickerport://lift?i={i}&mode={mode}")
    st = wait_state(wda, i, 10) if mode == "va" else (time.sleep(2) or "ready")
    if mode == "va" and st is None and wda.accept_alert():
        st = wait_state(wda, i, 8)
    if mode == "va":
        print("  va (Sticker Port's viewer): " + {"ready": "VisionKit found a subject", "nosubject":
              "VisionKit found no subject", None: "the viewer didn't show up"}.get(st, f"VisionKit: {st}"))
    else:
        print("  ql (Quick Look):")
    opened = ui_labels(dump(f"{i + 1}-{mode}-1-open"))
    if st not in ("ready", "nosubject"):
        return "noviewer"
    x, y = press_point(wda, mode)
    for n, secs in enumerate((HOLD, HOLD + 1.3), 1):
        wda.hold(x, y, secs)
        time.sleep(0.6)
        held = ui_labels(dump(f"{i + 1}-{mode}-2-held{n}"))
        new = [l.split(": ", 1)[-1] for l in held if l not in opened]     # a menu, if one came up
        print(f"    touch and hold {secs:.1f} s: " + ("; ".join(new[:12]) or "nothing came up"))
        btn = wait_add_button(wda, 2)
        if btn:
            wda.click(btn)
            time.sleep(1.5)
            dump(f"{i + 1}-{mode}-3-added")
            print("    tapped Add Sticker ✅")
            return "added"
        wda.tap(wda.width * 0.08, wda.height * 0.5)       # close any menu
        time.sleep(0.8)
    return "nosubject" if st == "nosubject" else "nomenu"


def probe():
    """Tries the first few stickers (STICKER_PROBE, default 4) in both viewers and keeps the one that works."""
    folder = os.path.join(DIR, "probe-" + time.strftime("%Y%m%d-%H%M%S"))
    os.makedirs(folder)
    state = load_state()
    first = state.get("next", 0)
    bridge, wda = connect()

    def dump(name):
        try:
            xml = wda.source()
            with open(os.path.join(folder, name + ".xml"), "w") as f:
                f.write(xml)
            wda.screenshot(os.path.join(folder, name + ".png"))
            return xml
        except WDAError:
            return ""

    worked = {"va": 0, "ql": 0}
    tried = {"va": 0, "ql": 0}
    results = state.setdefault("results", {})
    total = None
    try:
        wda.open_url(f"stickerport://lift?i={first}&mode=va")
        total = read_total(wda) or state.get("total")
        last = min(first + int(os.environ.get("STICKER_PROBE", "4")), total or first + 4)
        for i in range(first, last):
            say(f"Sticker {i + 1}")
            for mode in ("va", "ql"):
                res = probe_one(wda, i, mode, dump)
                tried[mode] += 1
                results[str(i)] = res
                if res == "added":
                    worked[mode] += 1
                    state["added"] = state.get("added", 0) + 1
                    break
            state["next"] = i + 1
            save_state(state)
        best = max(("va", "ql"), key=lambda m: (worked[m], m == "va"))
        if worked[best]:
            other = "ql" if best == "va" else "va"
            state.update(mode=best, total=total or state.get("total"))
            save_state(state)
            say(f"✅ Add Sticker works: {worked['va']} of {tried['va']} in Sticker Port's viewer, "
                f"{worked['ql']} of {tried['ql']} in Quick Look.")
            print(f"The run uses {best}, and tries {other} when a sticker doesn't go in. Check the new ones in "
                  f"Messages › + › Stickers.\nThen: {CLI} start   (about {((total or 0) - last) * 6 / 3600:.1f} h)")
        else:
            say(f"Add Sticker didn't come up for stickers {first + 1}–{last}.")
            print(f"Screens and UI trees: {folder}")
    finally:
        with open(os.path.join(folder, "state.json"), "w") as f:
            json.dump({"worked": worked, "tried": tried}, f)
        bridge.stop()
    print(f"\nSaved: {folder}")


# ---------------------------------------------------------------- run

def run(only=None):
    if os.path.exists(STOP):
        os.remove(STOP)
    state = load_state()
    mode = os.environ.get("STICKER_MODE") or state.get("mode")
    if not mode:
        sys.exit("Run probe first (it works out how to add stickers on this iPhone).")
    results = state.setdefault("results", {})
    bridge, wda = connect()
    total = None
    restarts = 0
    started, done_here = time.time(), 0
    try:
        wda.open_url(f"stickerport://lift?i={state.get('next', 0)}&mode={mode}")
        total = read_total(wda) or state.get("total")
        if not total:
            raise WDAError("Couldn't read how many stickers there are. Is Sticker Port open with stickers imported?")
        state["total"] = total
        todo = only if only is not None else range(state.get("next", 0), total)
        log(f"adding {len(todo)} stickers ({mode} viewer), from {todo[0] + 1 if len(todo) else '-'} of {total}")
        if only is None and state.get("next", 0) == 0:
            notify(f"🧩 Adding {total} stickers to the iPhone's sticker drawer. Keep it plugged in and unlocked.")
        k = 0
        while k < len(todo):
            if os.path.exists(STOP):
                log("stopped (asked to)")
                break
            i = todo[k]
            try:
                res = add_one(wda, i, mode)
                if res != "added" and FALLBACK:           # text stickers: Quick Look selects the text instead
                    res2 = add_one(wda, i, "ql" if mode == "va" else "va")
                    res = "added" if res2 == "added" else f"{res}/{res2}"
            except WDAError as e:
                restarts += 1
                log(f"sticker {i + 1}: lost WebDriverAgent ({e}); restarting ({restarts})")
                if restarts > 8:
                    notify(f"⚠️ Stickers: stopped at {i + 1} of {total} — WebDriverAgent keeps dropping. Is the iPhone unlocked?")
                    raise
                bridge.stop()
                time.sleep(5)
                bridge, wda = connect()
                continue
            results[str(i)] = res
            if res == "added":
                state["added"] = state.get("added", 0) + 1
            else:
                log(f"sticker {i + 1}: {res}")
            if only is None:
                state["next"] = i + 1
            save_state(state)
            k += 1
            done_here += 1
            if done_here % 25 == 0:
                per = (time.time() - started) / done_here
                left = (len(todo) - k) * per
                log(f"{i + 1}/{total} · {state.get('added', 0)} added · {per:.1f} s each · about {left / 3600:.1f} h left")
            if done_here % 500 == 0:
                notify(f"🧩 Stickers: {i + 1} of {total} done.")
        failed = [int(k) for k, v in results.items() if v != "added"]
        if only is None and state.get("next", 0) >= total:
            msg = f"✅ All {total} stickers went through: {state.get('added', 0)} added"
            msg += f", {len(failed)} didn't (python3 imessage.py retry)." if failed else "."
            log(msg)
            notify(msg + " You can delete WebDriverAgent and Sticker Port now.")
    finally:
        bridge.stop()


# ---------------------------------------------------------------- WhatsApp

def wa_predicate():
    return " OR ".join(f"label CONTAINS[c] '{l}' OR name CONTAINS[c] '{l}'" for l in WA_LABELS)


def wa_total(wda, timeout=10):
    """'<sent> of <total> packs added to WhatsApp' (or 'All <n> packs…') on Sticker Port's Packs tab."""
    end = time.time() + timeout
    while time.time() < end:
        el = wda.find("accessibility id", "sp-packs")
        m = re.search(r"(\d+) packs", str(wda.attr(el, "label") or "")) if el else None
        if m:
            return int(m.group(1))
        time.sleep(0.3)
    return None


def wa_one(wda, k):
    """Hands pack k to WhatsApp and taps its Add button: 'added', 'tapped', 'noadd' or 'nowhatsapp'."""
    wda.open_url(f"stickerport://whatsapp?pack={k}")
    time.sleep(0.8)
    end, in_wa = time.time() + 20, False
    while time.time() < end:
        alert = wda.alert_text()
        if alert and "paste" in alert.lower():           # iOS: "WhatsApp would like to paste from Stickers"
            try:
                wda.accept_alert_named("Allow Paste")
            except WDAError:
                wda.accept_alert()
            continue
        if wda.active_app() == WA_BUNDLE:
            in_wa = True
            el = wda.find("predicate string", wa_predicate())
            if el:
                wda.click(el)
                gone_by = time.time() + 6
                while time.time() < gone_by:
                    time.sleep(0.5)
                    if wda.alert_text():                   # WhatsApp asking once more ("Add" / "OK")
                        wda.accept_alert()
                        continue
                    if not wda.find("predicate string", wa_predicate()):
                        return "added"
                return "tapped"
        time.sleep(0.4)
    return "noadd" if in_wa else "nowhatsapp"


def run_whatsapp(only=None):
    if os.path.exists(STOP):
        os.remove(STOP)
    state = load_state()
    wa = state.setdefault("wa", {})
    results = wa.setdefault("results", {})
    bridge, wda = connect()
    folder = os.path.join(DIR, "wa-" + time.strftime("%Y%m%d-%H%M%S"))
    dumps = 0
    restarts = 0
    try:
        wda.open_url("stickerport://whatsapp")
        total = wa_total(wda) or wa.get("total")
        if not total:
            raise WDAError("Couldn't read how many packs there are. Is Sticker Port open with stickers imported?")
        wa["total"] = total
        todo = only if only is not None else list(range(wa.get("next", 0), total))
        log(f"WhatsApp: adding {len(todo)} packs (of {total})")
        if only is None and wa.get("next", 0) == 0:
            notify(f"🟢 Adding {total} sticker packs to WhatsApp. Keep the iPhone plugged in and unlocked.")
        k, started, done_here, failed_in_a_row = 0, time.time(), 0, 0
        while k < len(todo):
            if os.path.exists(STOP):
                log("stopped (asked to)")
                break
            i = todo[k]
            try:
                res = wa_one(wda, i)
            except WDAError as e:
                restarts += 1
                log(f"pack {i + 1}: lost WebDriverAgent ({e}); restarting ({restarts})")
                if restarts > 8:
                    notify(f"⚠️ WhatsApp packs: stopped at {i + 1} of {total}. Is the iPhone unlocked?")
                    raise
                bridge.stop()
                time.sleep(5)
                bridge, wda = connect()
                continue
            results[str(i)] = res
            if res in ("added", "tapped"):
                failed_in_a_row = 0
            else:
                failed_in_a_row += 1
                log(f"pack {i + 1}: {res}")
                if dumps < 3:                                 # what was on screen, for fixing the script
                    dumps += 1
                    os.makedirs(folder, exist_ok=True)
                    try:
                        with open(os.path.join(folder, f"pack{i + 1}.xml"), "w") as f:
                            f.write(wda.source())
                        wda.screenshot(os.path.join(folder, f"pack{i + 1}.png"))
                        labels = ui_labels(open(os.path.join(folder, f"pack{i + 1}.xml")).read())
                        log("  on screen: " + "; ".join(labels[:20]))
                    except (WDAError, OSError):
                        pass
                if failed_in_a_row >= 3:
                    msg = (f"WhatsApp packs: 3 in a row didn't go in (last: {res}). Stopped at {i + 1} of {total}. "
                           f"Screens saved in {folder}.")
                    log(msg)
                    notify("⚠️ " + msg)
                    break
            if only is None:
                wa["next"] = i + 1
            save_state(state)
            k += 1
            done_here += 1
            if done_here % 10 == 0:
                per = (time.time() - started) / done_here
                log(f"WhatsApp {i + 1}/{total} · {per:.1f} s each · about {(len(todo) - k) * per / 60:.0f} min left")
        added = sum(1 for v in results.values() if v in ("added", "tapped"))
        if only is None and wa.get("next", 0) >= total:
            failed = [int(x) + 1 for x, v in results.items() if v not in ("added", "tapped")]
            msg = f"✅ WhatsApp: {added} of {total} packs added"
            msg += f"; these didn't go in: {failed[:20]} (python3 imessage.py whatsapp retry)." if failed else "."
            log(msg)
            notify(msg)
        wda.open_url("stickerport://whatsapp")
    finally:
        save_state(state)
        bridge.stop()


def diagnose():
    """Starts WebDriverAgent once and shows what the iPhone's log says about it; keeps copies in diag-<time>/."""
    check_os()
    try:
        runner = need_wda()
    except WDAError as e:
        sys.exit(str(e))
    say("Starting WebDriverAgent once while reading the iPhone's log (up to a minute)…")
    crashes_before = crash_names()
    bridge, err = Bridge(runner), ""
    try:
        bridge.start(timeout=90)
    except WDAError as e:
        err = str(e)
    if not err:
        bridge.stop()
        print(f"WebDriverAgent starts fine. Next: {CLI} whatsapp")
        return
    folder = os.path.join(DIR, "diag-" + time.strftime("%Y%m%d-%H%M%S"))
    os.makedirs(folder)
    if os.path.exists(bridge.phone_log):
        shutil.copy(bridge.phone_log, os.path.join(folder, "iphone.log"))
    reasons = wda_reasons(phone_log_entries(bridge.phone_log))
    with open(os.path.join(folder, "why.txt"), "w") as f:
        f.write("\n".join(bridge.lines) + "\n\n" + "\n".join(f"{t} {p}: {m}" for _, t, p, m in reasons) + "\n")
    say("What the iPhone's log said:")
    for _, t, proc, msg in telling(reasons, 14, context=True):
        print(f"  {t} {proc}: {gist(msg, 200)}")
    if not reasons:
        print("  nothing about WebDriverAgent. Is the iPhone unlocked and plugged into this Pi?")
    launcher = [re.sub(r"\s*\(untrusted developer certificate[^)]*\)?", "", l.strip())
                for l in bridge.lines if re.search(r"error|fail|bootstrap", l, re.I)][:4]
    if launcher:
        say("What the launcher said:")
        print("\n".join("  " + l[:220] for l in launcher))
    time.sleep(2)
    crashed = sorted(n for n in crash_names() - crashes_before if re.search(r"WebDriverAgent|XCTRunner|xctest", n, re.I))
    if crashed:
        path = os.path.join(folder, crashed[-1].split("/")[-1])
        ok, _ = tools("crash_logs", "pull", crashed[-1], path, timeout=60)
        say("WebDriverAgent crashed on the iPhone:")
        print("  " + ((crash_summary(path) or "(couldn't read the report)") if ok else "(couldn't copy the report)"))
    print(f"\n{err}\n\nSaved in {folder}")


def start(cmd="run"):
    if running():
        sys.exit("Already running. status / log / stop.")
    os.makedirs(DIR, exist_ok=True)
    out_path = os.path.join(DIR, "run.out")
    out_seen = os.path.getsize(out_path) if os.path.exists(out_path) else 0
    out = open(out_path, "a")     # exit messages and tracebacks; the log itself goes to run.log
    p = subprocess.Popen([sys.executable, os.path.abspath(__file__), cmd], stdout=out, stderr=subprocess.STDOUT,
                         stdin=subprocess.DEVNULL, start_new_session=True)
    with open(PID, "w") as f:
        f.write(str(p.pid))
    print("Starting WebDriverAgent on the iPhone (up to a minute)…", flush=True)
    seen = os.path.getsize(LOG) if os.path.exists(LOG) else 0
    for _ in range(120):
        time.sleep(1)
        try:
            with open(LOG) as f:
                f.seek(seen)
                new = f.read()
        except OSError:
            new = ""
        if "WebDriverAgent at" in new:
            print(f"Running. It keeps going if you close SSH.\n  progress: {CLI} status\n  stop:     {CLI} stop")
            return
        if p.poll() is not None:
            reason = next((l.split(" ", 2)[-1] for l in reversed(new.splitlines())
                           if "Couldn't go on:" in l), "").replace("Couldn't go on: ", "")
            if not reason:
                try:
                    with open(out_path, errors="replace") as f:
                        f.seek(out_seen)
                        said = f.read().strip()
                except OSError:
                    said = ""
                reason = (new.strip()[-600:] + "\n" + said[-900:]).strip() or f"No reason given. See: {CLI} log"
            last = new[new.rfind("starting WebDriverAgent"):] if "starting WebDriverAgent" in new else new
            iphone = [l.split("  iphone: ", 1)[1] for l in last.splitlines() if "  iphone: " in l]
            print("It stopped before it began.\n" + reason)
            if iphone:
                print("\nThe iPhone's log said:\n" + "\n".join("  " + l for l in iphone))
            return
    print(f"Still starting… check with: {CLI} status")


def running():
    try:
        pid = int(open(PID).read())
        os.kill(pid, 0)
        return pid
    except (OSError, ValueError):
        return None


def stop():
    pid = running()
    open(STOP, "w").close()
    if not pid:
        print("Not running.")
        return
    print("Stopping after the current sticker…")
    for _ in range(30):
        if not running():
            break
        time.sleep(1)
    else:
        os.killpg(pid, signal.SIGTERM)
    print("Stopped. start picks up where it left off.")


def status():
    st = load_state()
    total, nxt, added = st.get("total"), st.get("next", 0), st.get("added", 0)
    failed = [k for k, v in st.get("results", {}).items() if v != "added"]
    print("Running" if running() else "Not running")
    wa = st.get("wa") or {}
    if wa.get("total"):
        ok = sum(1 for v in wa.get("results", {}).values() if v in ("added", "tapped"))
        print(f"WhatsApp: {wa.get('next', 0)} of {wa['total']} packs gone through · {ok} added")
    if total:
        print(f"iMessage stickers: {nxt} of {total} gone through · {added} added · {len(failed)} didn't go in")
    elif st.get("mode"):
        print(f"iMessage stickers: probe worked ({st['mode']} viewer); not started yet")
    print("Last log lines:")
    tail(8)


def tail(n=30):
    try:
        print("".join(open(LOG).readlines()[-n:]), end="")
    except OSError:
        pass


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "help"
    if cmd == "setup":
        setup(update="--update" in sys.argv)
    elif cmd in ("install-wda", "install-app"):
        install_over_wifi("wda" if cmd == "install-wda" else "app")
    elif cmd == "probe":
        probe()
    elif cmd == "run":
        run()
    elif cmd == "whatsapp":
        if len(sys.argv) > 2 and sys.argv[2] == "retry":
            wa = load_state().get("wa") or {}
            failed = sorted(int(k) for k, v in wa.get("results", {}).items() if v not in ("added", "tapped"))
            if not failed:
                sys.exit("No WhatsApp packs to retry.")
            print(f"Retrying {len(failed)} packs.")
            run_whatsapp(only=failed)
        else:
            start("run-whatsapp")
    elif cmd == "run-whatsapp":
        run_whatsapp()
    elif cmd == "diagnose":
        diagnose()
    elif cmd == "start":
        start()
    elif cmd == "stop":
        stop()
    elif cmd == "status":
        status()
    elif cmd == "log":
        tail(60)
    elif cmd == "retry":
        st = load_state()
        failed = sorted(int(k) for k, v in st.get("results", {}).items() if v != "added")
        if not failed:
            sys.exit("Nothing to retry.")
        if len(sys.argv) > 2 and sys.argv[2] in ("va", "ql"):
            os.environ["STICKER_MODE"] = sys.argv[2]        # retry ql: try the leftovers in Quick Look
        print(f"Retrying {len(failed)} stickers.")
        run(only=failed)
    else:
        print(__doc__)


if __name__ == "__main__":
    background = sys.argv[1:2] in (["run"], ["run-whatsapp"])
    try:
        main()
    except WDAError as e:
        log(f"Couldn't go on: {e}")
        print(f"\n{e}", file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
    except SystemExit as e:
        if background and isinstance(e.code, str) and e.code:
            log(f"Couldn't go on: {e.code}")
        raise
    except Exception as e:
        if background:
            log(f"Couldn't go on: {type(e).__name__}: {e} (details: {DIR}/run.out)")
        raise
