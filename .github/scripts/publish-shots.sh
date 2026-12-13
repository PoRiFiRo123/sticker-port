#!/usr/bin/env bash
# publish-shots.sh <folder> <prefix>: adds <prefix>-<name>.png files to the ci-screenshots branch,
# so they can be read without downloading artifacts:
#   gh api repos/PoRiFiRo123/room-lights/contents/ios-home.png?ref=ci-screenshots
set -e
SRC=$(cd "$1" && pwd); PREFIX=$2
REPO="https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git"
TMP=$(mktemp -d)
cd "$TMP"
git init -q -b ci-screenshots
git fetch -q --depth 1 "$REPO" ci-screenshots 2>/dev/null && git checkout -q FETCH_HEAD -- . 2>/dev/null || true
for f in "$SRC"/*.png; do cp "$f" "$PREFIX-$(basename "$f")"; done
git -c user.name=ci -c user.email=ci@users.noreply.github.com add .
git -c user.name=ci -c user.email=ci@users.noreply.github.com commit -qm "$PREFIX screenshots for ${GITHUB_SHA} (run ${GITHUB_RUN_NUMBER})"
for i in 1 2 3; do git push -fq "$REPO" HEAD:ci-screenshots && exit 0; sleep 5; done
