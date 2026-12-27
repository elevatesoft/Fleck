#!/usr/bin/env bash
set -euo pipefail

readonly script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly repo_root="$(cd -- "$script_dir/.." && pwd -P)"
readonly package_manifest="$repo_root/Package.swift"
readonly dictation_gate="$repo_root/Sources/FleckCore/DictationModels.swift"
readonly corrected_packager="$repo_root/Scripts/build-pre-astra-corrected-build.sh"
readonly input_builder="$repo_root/Scripts/build-parakeet-test-app.sh"
readonly identity_tool="$repo_root/Scripts/fleck-build-identity.py"

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

for required in \
  "$package_manifest" \
  "$dictation_gate" \
  "$corrected_packager" \
  "$input_builder" \
  "$identity_tool"; do
  [[ ! -L "$required" && -f "$required" ]] || fail "required source is missing or unsafe: $required"
done

# The Enhanced Local candidate may be packaged in either build configuration, but only for
# explicit enhanced-candidate builds: public and non-enhanced builds keep no such define.
/usr/bin/python3 - "$package_manifest" "$dictation_gate" <<'PY'
import sys

manifest_path, gate_path = sys.argv[1:]
with open(manifest_path, encoding="utf-8") as handle:
    manifest = handle.read()
if ".when(configuration: .debug)" in manifest:
    sys.exit("error: the package manifest still restricts a setting to the debug configuration")
marker = "if enhancedCandidateEnabled {"
start = manifest.find(marker)
if start < 0:
    sys.exit("error: the package manifest has no enhanced-candidate section")
opening = manifest.index("{", start)
depth = 0
closing = None
for position in range(opening, len(manifest)):
    character = manifest[position]
    if character == "{":
        depth += 1
    elif character == "}":
        depth -= 1
        if depth == 0:
            closing = position
            break
if closing is None:
    sys.exit("error: the enhanced-candidate section is unterminated")
body = manifest[opening : closing + 1]
outside = manifest[:opening] + manifest[closing + 1 :]
for setting in (
    '"CLEAN_DICTATION_ENHANCED_CANDIDATE_REQUESTED"',
    '"CLEAN_DICTATION_ENHANCED_CANDIDATE"',
):
    if setting not in body:
        sys.exit(f"error: the enhanced-candidate section does not define {setting}")
    if setting in outside:
        sys.exit(f"error: {setting} is defined outside the enhanced-candidate section")
with open(gate_path, encoding="utf-8") as handle:
    gate = handle.read()
guard = "#if CLEAN_DICTATION_ENHANCED_CANDIDATE_REQUESTED && !CLEAN_DICTATION_ENHANCED_CANDIDATE"
if guard not in gate:
    sys.exit("error: the requested-candidate flag is no longer guarded by the implementation flag")
PY

configuration_default='readonly configuration="${configuration:-Debug}"'
release_argument="\"\$2\" == 'Release'"
configuration_threading='--configuration "$configuration"'

/usr/bin/grep -Fq "$configuration_default" "$corrected_packager" \
  || fail 'corrected packager no longer defaults to the Debug configuration'
/usr/bin/grep -Fq "$release_argument" "$corrected_packager" \
  || fail 'corrected packager no longer accepts an explicit Release configuration'
/usr/bin/grep -Fq -e "$configuration_threading" "$corrected_packager" \
  || fail 'corrected packager does not pass its configuration to the build identity tool'
/usr/bin/grep -Fq -e "$configuration_threading" "$input_builder" \
  || fail 'Parakeet input builder does not accept the package configuration'
/usr/bin/grep -Fq "$configuration_default" "$input_builder" \
  || fail 'Parakeet input builder no longer defaults to the Debug configuration'
/usr/bin/grep -Fq "$release_argument" "$input_builder" \
  || fail 'Parakeet input builder no longer accepts an explicit Release configuration'
/usr/bin/grep -Fq "readonly swift_configuration='release'" "$input_builder" \
  || fail 'Parakeet input builder does not map Release to the release Swift configuration'
/usr/bin/grep -Fq 'begin.add_argument("--configuration", required=True, choices=("Debug", "Release"))' \
  "$identity_tool" \
  || fail 'build identity tool does not accept the Debug and Release configurations'

printf '%s\n' \
  'Candidate release path is explicit, opt-in, and keeps the enhanced-candidate flags scoped.'
