#!/bin/bash
# usage: verify-vocabulary-joint.sh ABSOLUTE_DIR
set -euo pipefail
readonly directory="${1:?usage: verify-vocabulary-joint.sh ABSOLUTE_DIR}"
readonly pins="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/vocabulary-joint.SHA256SUMS"
if [[ -L "$directory" || ! -d "$directory" ]] \
  || [[ -n "$(/usr/bin/find "$directory" -type l -print -quit)" ]]; then
  printf 'error: Vocabulary joint directory is missing or unsafe: %s\n' "$directory" >&2
  exit 1
fi
actual="$(cd "$directory" && /usr/bin/find . -type f -print | LC_ALL=C /usr/bin/sort)"
expected="$(/usr/bin/awk '{ print $2 }' "$pins" | LC_ALL=C /usr/bin/sort)"
if [[ "$actual" != "$expected" ]]; then
  printf '%s\n' 'error: Vocabulary joint does not contain exactly the pinned files' >&2
  exit 1
fi
(cd "$directory" && /usr/bin/shasum -a 256 --check --status "$pins") \
  || { printf '%s\n' 'error: Vocabulary joint differs from its pins' >&2; exit 1; }
