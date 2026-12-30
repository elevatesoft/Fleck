#!/bin/bash
# Build, stamp, ad-hoc sign and package the full-edition 2.0.0 app from the checked-out commit.
# usage: build-public-release.sh OUTPUT_DIR (--candidate | --ci-run ID)
# FLECK_SPARKLE_PUBLIC_KEY is the public update key shipped in 1.15.x.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
usage() { echo "usage: $0 OUTPUT_DIR (--candidate | --ci-run ID)" >&2; exit 2; }
[[ $# -ge 2 ]] || usage
output="$(cd "$1" && pwd)"
case "$2" in
  --candidate) [[ $# == 2 ]] || usage; build_mode=(--local-candidate); stamp_mode=(--local-candidate) ;;
  --ci-run) [[ $# == 3 ]] || usage; build_mode=(--ci-run "$3"); stamp_mode=()
    [[ -n "${FLECK_POSTHOG_PROJECT_TOKEN:-}" ]] || { echo "set FLECK_POSTHOG_PROJECT_TOKEN for a release" >&2; exit 1; } ;;
  *) usage ;;
esac
: "${FLECK_SPARKLE_PUBLIC_KEY:?set the 1.15.x public update key}"
commit="$(git -C "$repo" rev-parse HEAD)"

app="$(python3 -B "$repo/Scripts/fleck-manual-release.py" --edition full --stage-sparkle \
  --source-commit "$commit" --output "$output" "${build_mode[@]}" \
  ${FLECK_CLEANUP_ENGINE:+--cleanup-engine "$FLECK_CLEANUP_ENGINE"} \
  ${FLECK_VOCABULARY_JOINT:+--vocabulary-joint "$FLECK_VOCABULARY_JOINT"} | tee "$output/stage-build.log" | tail -n 1)"
directory="$(dirname "$app")"
receipt="$directory/sparkle-stage-receipt.json"
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$receipt" "$1"; }
package=(python3 -B "$repo/Scripts/fleck-stable-update-package.py")
inputs=(--edition full --signing-profile ad-hoc --public-key "$FLECK_SPARKLE_PUBLIC_KEY" --app "$app"
  --source-commit "$commit" --build-number "$(field buildNumber)" --build-id "$(field buildID)"
  --build-date "$(field buildDate)" ${stamp_mode[@]+"${stamp_mode[@]}"})

"${package[@]}" stamp "${inputs[@]}"

sparkle="$app/Contents/Frameworks/Sparkle.framework"
for item in XPCServices/Downloader.xpc XPCServices/Installer.xpc Autoupdate Updater.app; do
  codesign --force --sign - --preserve-metadata=entitlements "$sparkle/Versions/B/$item"
done
codesign --force --sign - "$sparkle"
codesign --force --sign - --identifier com.harryjin.fleck.agent "$app/Contents/SharedSupport/fleck-agent"
helper="$app/Contents/SharedSupport/fleck-cleanup-helper"
[[ ! -f "$helper" ]] || codesign --force --sign - --identifier com.harryjin.fleck.cleanup-helper "$helper"
codesign --force --sign - --identifier com.harryjin.fleck \
  --requirements '=designated => identifier "com.harryjin.fleck"' "$app"

"${package[@]}" package "${inputs[@]}" --output "$directory" > "$directory/package-receipt.json"
zip=("$directory"/*-arm64.zip)
(cd "$directory" && name="$(basename "${zip[0]}")" &&
  echo "$(shasum -a 256 "$name" | cut -d' ' -f1)  ${name// /.}" > SHA256SUMS.txt)
echo "$directory"
