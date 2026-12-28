#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

usage() {
  printf 'usage: %s key <package-root> <toolchain-id> <environment-id> <graph-id>\n' "${0##*/}" >&2
  printf '       %s probe  (0: driver candidate; 3: unsupported; other: error)\n' "${0##*/}" >&2
  exit 2
}

sha256() {
  shasum -a 256 | cut -d ' ' -f 1
}

key() {
  [[ -n "$1" && -n "$2" && -n "$3" && -n "$4" ]] || usage
  local manifest="$1/Package.swift" lock="$1/Package.resolved" path
  local toolchain environment graph manifest_hash lock_hash
  for path in "$manifest" "$lock"; do
    if [[ ! -f "$path" || -L "$path" ]]; then
      printf 'error: expected a regular %s\n' "${path##*/}" >&2
      exit 1
    fi
  done
  toolchain="$(printf '%s' "$2" | sha256)"
  environment="$(printf '%s' "$3" | sha256)"
  graph="$(printf '%s' "$4" | sha256)"
  manifest_hash="$(sha256 < "$manifest")"
  lock_hash="$(sha256 < "$lock")"
  printf 'fleck-swift-cas-v1-%s-%s-%s-%s-%s\n' \
    "$toolchain" "$environment" "$graph" "$manifest_hash" "$lock_hash"
}

unsupported() {
  printf 'Swift cache trial unsupported: %s\n' "$1" >&2
  exit 3
}

require_flags() {
  local help="$1" flag
  shift
  for flag in "$@"; do
    if grep -Eq "(^|[[:space:]/,])${flag}([[:space:]/,]|$)" <<< "$help"; then
      continue
    elif [[ "$?" == 1 ]]; then
      unsupported "missing $flag"
    else
      printf 'error: failed to inspect help for %s\n' "$flag" >&2
      exit 1
    fi
  done
}

probe() (
  driver_help="$(swiftc -help-hidden)" || {
    printf 'error: cannot read Swift driver help\n' >&2
    exit 1
  }
  require_flags "$driver_help" -driver-print-jobs -explicit-module-build \
    -cache-compile-job -cas-path -Rcache-compile-job
  package_help="$(swift build --help-hidden)" || {
    printf 'error: cannot read SwiftPM build help\n' >&2
    exit 1
  }
  require_flags "$package_help" --scratch-path --disable-automatic-resolution --build-tests -Xswiftc

  state_dir="$(mktemp -d "${TMPDIR:-/tmp}/fleck-swift-cache.XXXXXX")"
  trap 'rm -rf -- "$state_dir"' EXIT
  state_dir="$(cd -- "$state_dir" && pwd -P)"
  mkdir "$state_dir/home"
  printf 'public struct CacheProbe {}\n' > "$state_dir/Probe.swift"
  if HOME="$state_dir/home" TMPDIR="$state_dir" swiftc -driver-print-jobs \
    -c -parse-stdlib -module-name CacheProbe -module-cache-path "$state_dir/modules" \
    -explicit-module-build -cache-compile-job -Rcache-compile-job -cas-path "$state_dir/cas" \
    "$state_dir/Probe.swift" -o "$state_dir/Probe.o" > "$state_dir/jobs"; then
    :
  else
    printf 'error: Swift driver job planning failed (status %s)\n' "$?" >&2
    exit 1
  fi

  if awk '
    / -frontend / && / -primary-file / {
      primary = 1
      if (/ -cache-compile-job / && / -Rcache-compile-job / && / -cas-path /) cached = 1
    }
    END {
      if (!primary) exit 2
      if (!cached) exit 3
    }
  ' "$state_dir/jobs"; then
    printf 'driver-candidate\n'
  elif [[ "$?" == 3 ]]; then
    unsupported 'driver dropped cache flags from the primary compile job'
  else
    printf 'error: Swift driver did not print a primary compile job\n' >&2
    exit 1
  fi
)

case "${1:-}" in
  key)   [[ $# == 5 ]] || usage; key "$2" "$3" "$4" "$5" ;;
  probe) [[ $# == 1 ]] || usage; probe ;;
  *)     usage ;;
esac
