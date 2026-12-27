#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || "$1" != /* ]]; then
  printf 'usage: %s ABSOLUTE_CLEANUP_ENGINE_DIR\n' "${0##*/}" >&2
  exit 2
fi
readonly engine="$1"
readonly scripts="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly pins="$(/bin/cat "$scripts/cleanup-engine.SHA256SUMS")"
die() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}
[[ ! -L "$engine" && -d "$engine" ]] || die "cleanup engine directory is missing or unsafe: $engine"
[[ -z "$(/usr/bin/find "$engine" ! -type f ! -type d -print -quit)" ]] \
  || die "cleanup engine contains a symlink or special file: $engine"
actual="$(cd -- "$engine" && /usr/bin/find . -type f | LC_ALL=C /usr/bin/sort)"
pinned="$(/usr/bin/awk '{print $2}' <<<"$pins" | LC_ALL=C /usr/bin/sort)"
[[ "$actual" == "$pinned" ]] || die "cleanup engine does not contain exactly the pinned files: $engine"
(cd -- "$engine" && /usr/bin/shasum -a 256 -c - >/dev/null <<<"$pins") \
  || die "cleanup engine differs from the pinned hashes: $engine"
