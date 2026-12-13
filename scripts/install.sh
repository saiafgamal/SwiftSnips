#!/bin/bash
# Builds and installs SwiftSnips into /Applications, but only from a clean checkout
# that matches origin/main exactly. The installed app can then never run code that
# is not on GitHub. The build is moved, not copied, so only one SwiftSnips.app exists.
set -euo pipefail
cd "$(dirname "$0")/.."

git fetch --quiet origin main
if [ -n "$(git status --porcelain)" ]; then
  echo "Refusing to install: the checkout has uncommitted changes. Commit and push them first." >&2
  exit 1
fi
if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
  echo "Refusing to install: HEAD is not origin/main. Push or pull until they match." >&2
  exit 1
fi

bash scripts/build.sh

app=/Applications/SwiftSnips.app
osascript -e 'tell application id "me.saiaf.swiftsnips" to quit' >/dev/null 2>&1 || true
for _ in $(seq 20); do pgrep -f "$app/Contents/MacOS/SwiftSnips" >/dev/null || break; /bin/sleep 0.5; done
if pgrep -f "$app/Contents/MacOS/SwiftSnips" >/dev/null; then
  echo "SwiftSnips is still running (unsaved edits?). Quit it, then run this again." >&2
  exit 1
fi
rm -rf "$app.new"
mv dist/SwiftSnips.app "$app.new"
rm -rf "$app"
mv "$app.new" "$app"
open "$app"
echo "Installed $(git rev-parse --short HEAD) to $app"
