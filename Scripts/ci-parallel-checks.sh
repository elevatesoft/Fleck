#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf 'usage: %s package|bundle|tooling\n' "${0##*/}" >&2
  exit 2
}

[[ $# -eq 1 ]] || usage
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
unset FLECK_ENHANCED_CANDIDATE

case "$1" in
  package)
    python3 -B -m unittest discover -s Tests/Scripts -p test_build_identity.py
    python3 -B -m unittest discover -s Tests/Scripts -p test_build_inputs.py
    python3 -B -m unittest discover -s Tests/Scripts -p test_ci_docs_path.py
    python3 -B Scripts/fleck-build-identity.py check

    edition_test=Tests/Scripts/test_release_editions.py
    edition_gate=Scripts/test-release-edition-gates.sh
    if [[ -e "$edition_test" || -L "$edition_test" || -e "$edition_gate" || -L "$edition_gate" ]]; then
      if [[ ! -f "$edition_test" || ! -f "$edition_gate" ]]; then
        printf 'error: release-edition checks require both %s and %s\n' "$edition_test" "$edition_gate" >&2
        exit 1
      fi
      python3 -B -m unittest discover -s Tests/Scripts -p "${edition_test##*/}"
      "$edition_gate"
    fi

    swift build -c release --product Fleck
    swift build -c release --product fleck-agent
    bash Tests/Scripts/audit-agent-boundary.test.sh
    Scripts/audit-agent-boundary.sh
    Tests/Scripts/build-fleck-app-symbols.test.sh
    mkdir -p .build/ci-development-result
    result_file="$PWD/.build/ci-development-result/build-result.json"
    Scripts/build-fleck-app.sh --result-file "$result_file"
    app_path="$(Scripts/fleck-build-identity.py read-result \
      --repo "$PWD" --result-file "$result_file" --flavor development)"
    Scripts/check-release-size.sh "$app_path"
    Scripts/test-release-model-asset-exclusion.sh
    ;;
  bundle)
    unset FLECK_APP
    python3 -B -m unittest discover -s Tests/Scripts -p test_build_identity.py
    python3 -B Scripts/fleck-build-identity.py check
    bash Tests/Scripts/validate-macos-no-launch.test.sh
    Scripts/validate-macos.sh --bundle-only
    ;;
  tooling)
    unset FLECK_PERF_RUN FLECK_PERF_PREBUILT_RECEIPT
    python3 -B -m unittest discover -s Tests/Scripts -p test_validate_perf_prebuilt.py
    Tests/Scripts/prebuilt-perf-wrapper.test.sh
    python3 -B -m unittest discover -s Tests/Scripts -p test_appkit_preflight.py
    Scripts/test-nonempty-swift-test-runners.sh
    ;;
  *)
    usage
    ;;
esac
