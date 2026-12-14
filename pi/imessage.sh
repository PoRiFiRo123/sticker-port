#!/usr/bin/env bash
# Adds your Sticker Port stickers to the iPhone's own sticker drawer, from the Pi. Details: pi/imessage.py.
#   curl -fsSL https://raw.githubusercontent.com/PoRiFiRo123/sticker-port/main/pi/imessage.sh | bash -s setup
#   … | bash -s probe     … | bash -s start     … | bash -s status     … | bash -s stop
set -euo pipefail
DIR="${STICKER_PORT_DIR:-$HOME/.sticker-port}"
mkdir -p "$DIR"
curl -fsSL "https://raw.githubusercontent.com/PoRiFiRo123/sticker-port/main/pi/imessage.py" -o "$DIR/imessage.py.new"
mv "$DIR/imessage.py.new" "$DIR/imessage.py"
exec python3 "$DIR/imessage.py" "$@" </dev/null
