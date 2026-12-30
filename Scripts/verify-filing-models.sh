#!/usr/bin/env bash
set -euo pipefail

# --app-source checks what the app carries: everything but the weights, which it downloads, plus the recipe.
app_source=''
if [[ $# == 2 && "$1" == --app-source ]]; then
  app_source=1
  shift
fi
if [[ $# != 1 || "$1" != /* ]]; then
  printf 'usage: %s [--app-source] ABSOLUTE_FILING_MODELS_DIR\n' "${0##*/}" >&2
  exit 2
fi
readonly models="$1"
readonly scripts="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
pins="$(/bin/cat "$scripts/filing-models.SHA256SUMS")"
if [[ -n "$app_source" ]]; then
  pins="$(/usr/bin/grep -v '/weights/weight\.bin$' <<<"$pins")"
  pins+=$'\n'"$(/usr/bin/shasum -a 256 "$scripts/filing-model-recipe.json" | /usr/bin/awk '{print $1}')  ./recipe.json"
fi
readonly pins
die() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}
[[ ! -L "$models" && -d "$models" ]] || die "filing models directory is missing or unsafe: $models"
[[ -z "$(/usr/bin/find "$models" ! -type f ! -type d -print -quit)" ]] \
  || die "filing models contain a symlink or special file: $models"
actual="$(cd -- "$models" && /usr/bin/find . -type f | LC_ALL=C /usr/bin/sort)"
pinned="$(/usr/bin/awk '{print $2}' <<<"$pins" | LC_ALL=C /usr/bin/sort)"
[[ "$actual" == "$pinned" ]] || die "filing models do not contain exactly the pinned files: $models"
(cd -- "$models" && /usr/bin/shasum -a 256 -c - >/dev/null <<<"$pins") \
  || die "filing models differ from the pinned hashes: $models"
