#!/usr/bin/env bash
set -euo pipefail

readonly script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly gate="$script_dir/check-release-size.sh"
readonly verifier="$script_dir/verify-filing-models.sh"
readonly temp_root="$(cd -P -- "$(mktemp -d "${TMPDIR:-/tmp}/fleck-release-editions.XXXXXX")" && pwd)"
readonly app="$temp_root/Fleck.app"
readonly resources="$app/Contents/Resources"
readonly output="$temp_root/gate-output"
cleanup() {
  find "$temp_root" -depth -delete
}
trap cleanup EXIT

/bin/mkdir -p "$app/Contents/MacOS" "$app/Contents/SharedSupport" "$resources"
printf 'print("Fleck release edition fixture")\n' > "$temp_root/Fleck.swift"
xcrun swiftc "$temp_root/Fleck.swift" -o "$temp_root/Fleck"
/bin/cp "$temp_root/Fleck" "$app/Contents/MacOS/Fleck"
/bin/cp "$temp_root/Fleck" "$app/Contents/SharedSupport/fleck-agent"

printf 'public enum ModelNames { public enum NemotronStreaming { public static let decoderFile = "decoder" } }\nprint(ModelNames.NemotronStreaming.decoderFile)\n' \
  > "$temp_root/FluidAudioFixture.swift"
xcrun swiftc -module-name FluidAudio "$temp_root/FluidAudioFixture.swift" -o "$temp_root/FluidAudioFixture"
printf 'public enum NemotronThing { public static let value = 1 }\nprint(NemotronThing.value)\n' \
  > "$temp_root/NeMoFixture.swift"
xcrun swiftc -module-name NeMo "$temp_root/NeMoFixture.swift" -o "$temp_root/NeMoFixture"
printf 'public enum QwenThing { public static let value = 1 }\nprint(QwenThing.value)\n' \
  > "$temp_root/QwenFixture.swift"
xcrun swiftc -module-name Qwen "$temp_root/QwenFixture.swift" -o "$temp_root/QwenFixture"

reset_resources() {
  find "$resources" -depth -delete 2>/dev/null || true
  /bin/mkdir -p "$resources"
  /bin/cp "$temp_root/Fleck" "$app/Contents/MacOS/Fleck"
}

run_gate() {
  local label="$1"
  local expected_exit="$2"
  shift 2
  local actual_exit

  set +e
  "$gate" "$@" "$app" >"$output" 2>&1
  actual_exit=$?
  set -e
  if (( actual_exit != expected_exit )); then
    printf 'error: %s expected exit %s, got %s\n' \
      "$label" "$expected_exit" "$actual_exit" >&2
    cat "$output" >&2
    exit 1
  fi
}

run_temp_gate() {
  local label="$1"
  local expected_exit="$2"
  shift 2
  local actual_exit

  set +e
  "$temp_repo/Scripts/check-release-size.sh" "$@" "$app" >"$output" 2>&1
  actual_exit=$?
  set -e
  if (( actual_exit != expected_exit )); then
    printf 'error: %s expected exit %s, got %s\n' \
      "$label" "$expected_exit" "$actual_exit" >&2
    cat "$output" >&2
    exit 1
  fi
}

reset_resources
run_gate 'apple-speech accepts no models' 0
grep -Fq 'Release artifact contains no bundled model assets.' "$output"
printf 'Apple Speech-only edition accepted a bundle without model assets.\n'

reset_resources
/bin/mkdir -p "$resources/FilingModels/ce.mlmodelc/weights"
printf 'temporary fixture\n' > "$resources/FilingModels/ce.mlmodelc/weights/weight.bin"
run_gate 'apple-speech rejects filing models' 1
grep -Fq 'error: release artifact contains model assets:' "$output"
printf 'Apple Speech-only edition rejected bundled filing models.\n'

reset_resources
printf '{}\n' > "$resources/EnhancedModelManifest.json"
run_gate 'apple-speech rejects the model manifest' 1
grep -Fq 'error: release artifact contains model assets:' "$output"
printf 'Apple Speech-only edition rejected the model manifest.\n'

reset_resources
FLECK_ENHANCED_CANDIDATE=1 run_gate 'apple-speech rejects the enhanced environment' 2
grep -Fq 'unset FLECK_ENHANCED_CANDIDATE' "$output"
printf 'Apple Speech-only edition rejected the Enhanced environment flag.\n'

reset_resources
run_gate 'full edition rejects missing filing model source' 1 --edition full
grep -Fq 'full edition requires the pinned filing model source directory' "$output"
printf 'Full edition rejected a bundle without filing model source.\n'

reset_resources
ln -s "$temp_root" "$resources/FilingModelSource"
run_gate 'full edition rejects a symlinked filing model source directory' 1 --edition full
grep -Fq 'full edition requires the pinned filing model source directory' "$output"
printf 'Full edition rejected a symlinked filing model source directory.\n'

reset_resources
/bin/mkdir -p "$resources/FilingModelSource/ce.mlmodelc/weights"
printf 'temporary fixture\n' > "$resources/FilingModelSource/ce.mlmodelc/weights/weight.bin"
run_gate 'full edition rejects unpinned filing model source' 1 --edition full
grep -Fq 'filing models do not contain exactly the pinned files' "$output"
printf 'Full edition rejected filing model source outside the pinned file list.\n'

reset_resources
/bin/mkdir -p "$resources/FilingModelSource"
ln -s "$temp_root/Fleck" "$resources/FilingModelSource/vocab.txt"
run_gate 'full edition rejects symlinked filing model source' 1 --edition full
grep -Fq 'symlink or special file' "$output"
printf 'Full edition rejected a symlinked filing model source file.\n'

readonly temp_repo="$temp_root/repo"
readonly temp_models="$temp_root/models"
/bin/mkdir -p "$temp_repo/Scripts" "$temp_repo/Sources/FleckApp"
/bin/cp "$gate" "$temp_repo/Scripts/check-release-size.sh"
/bin/cp "$verifier" "$temp_repo/Scripts/verify-filing-models.sh"
printf '{"fixture":true}\n' > "$temp_repo/Scripts/filing-model-recipe.json"
printf 'struct Fixture {}\n' > "$temp_repo/Sources/FleckApp/EnhancedSpeechCapture.swift"
/bin/mkdir -p \
  "$temp_models/ce.mlmodelc/analytics" "$temp_models/ce.mlmodelc/weights" \
  "$temp_models/e5.mlmodelc/analytics" "$temp_models/e5.mlmodelc/weights"
for relative in \
  ./ce.mlmodelc/analytics/coremldata.bin ./ce.mlmodelc/coremldata.bin \
  ./ce.mlmodelc/model.mil ./ce.mlmodelc/weights/weight.bin \
  ./e5.mlmodelc/analytics/coremldata.bin ./e5.mlmodelc/coremldata.bin \
  ./e5.mlmodelc/model.mil ./e5.mlmodelc/weights/weight.bin ./vocab.txt; do
  printf 'fixture %s\n' "$relative" > "$temp_models/$relative"
done
(
  cd "$temp_models"
  for relative in \
    ./ce.mlmodelc/analytics/coremldata.bin ./ce.mlmodelc/coremldata.bin \
    ./ce.mlmodelc/model.mil ./ce.mlmodelc/weights/weight.bin \
    ./e5.mlmodelc/analytics/coremldata.bin ./e5.mlmodelc/coremldata.bin \
    ./e5.mlmodelc/model.mil ./e5.mlmodelc/weights/weight.bin ./vocab.txt; do
    printf '%s  %s\n' "$(/usr/bin/shasum -a 256 "$relative" | /usr/bin/awk '{print $1}')" "$relative"
  done
) > "$temp_repo/Scripts/filing-models.SHA256SUMS"

stage_full_app() {
  reset_resources
  /bin/mkdir -p "$resources/FilingModelSource"
  /bin/cp -R "$temp_models/ce.mlmodelc" "$temp_models/e5.mlmodelc" "$temp_models/vocab.txt" \
    "$resources/FilingModelSource/"
  /bin/rm -r "$resources/FilingModelSource/ce.mlmodelc/weights" \
    "$resources/FilingModelSource/e5.mlmodelc/weights"
  /bin/cp "$temp_repo/Scripts/filing-model-recipe.json" "$resources/FilingModelSource/recipe.json"
  /bin/mkdir -p "$resources/Fleck_FleckApp.bundle"
  printf '{}\n' > "$resources/Fleck_FleckApp.bundle/EnhancedModelManifest.json"
}

"$temp_repo/Scripts/verify-filing-models.sh" "$temp_models"
printf 'Pinned filing-model verifier accepted a matching fixture.\n'

stage_full_app
"$temp_repo/Scripts/verify-filing-models.sh" --app-source "$resources/FilingModelSource"
printf 'Pinned filing-model verifier accepted a matching app source fixture.\n'

stage_full_app
run_temp_gate 'full edition accepts pinned filing model source' 0 --edition full
grep -Fq 'Release artifact contains only the pinned filing model source.' "$output"
printf 'Full edition accepted filing model source matching the pinned hashes.\n'

stage_full_app
/bin/mkdir -p "$resources/FilingModels/ce.mlmodelc/weights"
printf 'temporary fixture\n' > "$resources/FilingModels/ce.mlmodelc/weights/weight.bin"
run_temp_gate 'full edition rejects bundled filing model weights' 1 --edition full
grep -Fq 'full edition must not bundle filing model weights' "$output"
printf 'Full edition rejected bundled filing model weights.\n'

reset_resources
/bin/mkdir -p "$resources/FilingModelSource"
/bin/cp -R "$temp_models/ce.mlmodelc" "$temp_models/e5.mlmodelc" "$temp_models/vocab.txt" \
  "$resources/FilingModelSource/"
/bin/rm -r "$resources/FilingModelSource/ce.mlmodelc/weights" \
  "$resources/FilingModelSource/e5.mlmodelc/weights"
/bin/cp "$temp_repo/Scripts/filing-model-recipe.json" "$resources/FilingModelSource/recipe.json"
run_temp_gate 'full edition rejects a missing resource manifest' 1 --edition full
grep -Fq 'full edition requires the bundled model manifest' "$output"
printf 'Full edition rejected a bundle without the resource manifest.\n'

stage_full_app
printf 'temporary fixture\n' > "$resources/payload.safetensors"
run_temp_gate 'full edition rejects unpinned weights' 1 --edition full
grep -Fq 'error: release artifact contains model assets:' "$output"
grep -Fq "$resources/payload.safetensors" "$output"
printf 'Full edition rejected unpinned model weights.\n'

stage_full_app
printf 'changed fixture\n' > "$resources/FilingModelSource/vocab.txt"
run_temp_gate 'full edition rejects changed filing model source' 1 --edition full
grep -Fq 'filing models differ from the pinned hashes' "$output"
printf 'Full edition rejected a changed filing model source file.\n'

stage_full_app
printf 'extra fixture\n' > "$resources/FilingModelSource/extra.bin"
run_temp_gate 'full edition rejects extra filing model source' 1 --edition full
grep -Fq 'filing models do not contain exactly the pinned files' "$output"
printf 'Full edition rejected an extra filing model source file.\n'

stage_full_app
/bin/mkdir -p "$temp_root/outside/Contents/Resources/FilingModels"
printf 'temporary fixture\n' > "$temp_root/outside/Contents/Resources/FilingModels/evil.safetensors"
ln -s "$temp_root/outside" "$resources/extra"
run_temp_gate 'full edition rejects weights behind a symlink' 1 --edition full
grep -Fq 'error: release artifact contains model assets:' "$output"
grep -Fq "$resources/extra/Contents/Resources/FilingModels/evil.safetensors" "$output"
printf 'Full edition rejected unpinned weights behind a symlink.\n'

stage_full_app
/bin/cp "$temp_root/FluidAudioFixture" "$app/Contents/MacOS/Fleck"
run_temp_gate 'full edition accepts FluidAudio Nemotron symbols' 0 --edition full
printf 'Full edition accepted the pinned FluidAudio Nemotron symbols.\n'

stage_full_app
/bin/cp "$temp_root/NeMoFixture" "$app/Contents/MacOS/Fleck"
run_temp_gate 'full edition rejects other Nemotron symbols' 1 --edition full
grep -Fq 'error: release executable contains candidate SDK symbol: Nemotron' "$output"
printf 'Full edition rejected Nemotron symbols outside FluidAudio.\n'

stage_full_app
/bin/cp "$temp_root/QwenFixture" "$app/Contents/MacOS/Fleck"
run_temp_gate 'full edition rejects Qwen symbols' 1 --edition full
grep -Fq 'error: release executable contains candidate SDK symbol: Qwen' "$output"
printf 'Full edition rejected Qwen symbols.\n'

stage_full_app
printf 'import FluidAudio\n' > "$temp_repo/Sources/FleckApp/FluidImport.swift"
run_temp_gate 'full edition rejects an active FluidAudio import' 1 --edition full
grep -Fq 'active FluidAudio import in release' "$output"
printf 'Full edition rejected an active FluidAudio import.\n'

printf 'import FleckEnhancedCandidateDependencies\nstruct EnhancedModelManager {}\nfunc make() { _ = EnhancedSpeechCapture() }\n' \
  > "$temp_repo/Sources/FleckApp/FluidImport.swift"
stage_full_app
run_temp_gate 'full edition accepts the Enhanced source graph' 0 --edition full
printf 'Full edition accepted the Enhanced source graph.\n'

reset_resources
run_temp_gate 'apple-speech rejects the Enhanced source graph' 1 --edition apple-speech
grep -Fq 'forbidden production source found' "$output"
printf 'Apple Speech-only edition rejected the Enhanced source graph.\n'

if "$verifier" "$temp_models" >"$output" 2>&1; then
  printf 'error: the repository pins unexpectedly accepted a fixture directory\n' >&2
  exit 1
fi
printf 'Repository pins rejected a fixture directory.\n'

if "$verifier" relative/path >"$output" 2>&1; then
  printf 'error: the verifier accepted a relative path\n' >&2
  exit 1
fi
printf 'Filing-model verifier rejected a relative path.\n'

printf 'Release edition gate fixtures passed.\n'
