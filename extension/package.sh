#!/usr/bin/env bash
# Builds the zip to upload to the Chrome Web Store: the extension without the
# developer-only files and without the manifest "key" (the store sets its own).
set -euo pipefail
cd "$(dirname "$0")"
version=$(python3 -c "import json;print(json.load(open('manifest.json'))['version'])")
out="dist/m3hungry-research-notes-$version.zip"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -r manifest.json icons src _locales "$tmp/"
python3 - "$tmp/manifest.json" <<'PY'
import json, sys
p = sys.argv[1]
m = json.load(open(p))
m.pop("key", None)
m["optional_host_permissions"] = ["https://*/*"]
json.dump(m, open(p, "w"), indent=2, ensure_ascii=False)
PY
mkdir -p dist
rm -f "$out"
(cd "$tmp" && zip -qr - .) > "$out"
echo "$out"
