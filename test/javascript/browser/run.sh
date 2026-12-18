#!/usr/bin/env bash
# Essais de la réduction des photos dans un vrai navigateur (Chromium ou Chrome, sans interface).
# Usage : test/javascript/browser/run.sh [chromium|google-chrome]
# Demande libvips (fixtures.rb) et la gem stimulus-rails ; ne touche à aucun serveur distant.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
browser=${1:-chromium}
site=$(mktemp -d)
trap 'kill "${server:-}" 2>/dev/null || true; rm -rf "$site"' EXIT

bundle exec ruby "$root/test/javascript/browser/fixtures.rb" "$site/fx"
cp "$(bundle exec gem contents stimulus-rails | grep 'stimulus.min.js$')" "$site/stimulus.js"
ln -s "$root/app/javascript/photos" "$site/photos"
ln -s "$root/app/javascript/controllers" "$site/controllers"
cp "$root/test/javascript/browser/harness.html" "$site/index.html"
cp "$root/test/javascript/browser/upload.html" "$site/upload.html"

python3 -I "$root/test/javascript/browser/server.py" "$site" 8765 &
server=$!
sleep 1
status=0
node "$root/test/javascript/browser/drive.mjs" "$browser" "http://127.0.0.1:8765/index.html${HARNESS_HASH:-}" "$site/profile" || status=1
node "$root/test/javascript/browser/drive.mjs" "$browser" "http://127.0.0.1:8765/upload.html" "$site/profile-upload" || status=1
exit "$status"
