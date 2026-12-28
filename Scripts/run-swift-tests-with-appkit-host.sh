#!/usr/bin/env bash
set -euo pipefail

if (( $# != 3 )); then
  printf 'usage: %s <package-root> <scratch-path-or-empty> <anchored-test-identifier-regex>\n' \
    "${0##*/}" >&2
  exit 2
fi
readonly script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

if [[ ${FLECK_NATIVE_CAPTURE_QA+x} ]]; then
  case "$FLECK_NATIVE_CAPTURE_QA" in
    0|1) ;;
    *)
      printf '%s\n' 'error: FLECK_NATIVE_CAPTURE_QA must be unset, 0, or 1' >&2
      exit 2
      ;;
  esac
fi

target_selected=0
test_target=''
if [[ ${FLECK_TEST_SWIFT_TARGET+x} ]]; then
  test_target="$FLECK_TEST_SWIFT_TARGET"
  if [[ ! "$test_target" =~ ^[A-Za-z_][A-Za-z0-9_-]*$ ]]; then
    printf '%s\n' 'error: FLECK_TEST_SWIFT_TARGET must be a non-empty safe Swift target name' >&2
    exit 2
  fi
  if [[ "${FLECK_TEST_SWIFT_BUILD_SYSTEM:-}" != swiftbuild ]]; then
    printf '%s\n' 'error: FLECK_TEST_SWIFT_TARGET requires FLECK_TEST_SWIFT_BUILD_SYSTEM=swiftbuild' >&2
    exit 2
  fi
  target_selected=1
fi
readonly target_selected test_target

readonly package_root="$1"
readonly scratch_path="$2"
readonly identifier_regex="$3"
readonly backlinks_selector='^FleckAppTests[.]([^/]+[/])?NotesPanelBacklinksPopoverReclaimsEditorSpace[(][^)]*[)]$'
readonly preflight_regex="${FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR:-}"
if [[ ${FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR+x} ]]; then
  if [[ "$identifier_regex" != '^.+$' || ${#preflight_regex} -le 2 ||
    ${#preflight_regex} -gt 160 || "$preflight_regex" != ^* ||
    "$preflight_regex" != *'$' || "$preflight_regex" = '^.+$' ||
    "$preflight_regex" = '^.*$' ]]; then
    printf '%s\n' 'error: native preflight requires a bounded anchored selector before a full-graph request' >&2
    exit 2
  fi
  set +e
  printf '' | /usr/bin/grep -E -- "$preflight_regex" >/dev/null 2>&1
  preflight_regex_status=$?
  set -e
  if (( preflight_regex_status == 2 )); then
    printf 'error: invalid native preflight selector: %s\n' "$preflight_regex" >&2
    exit 2
  fi
fi
ci_shard=0
if [[ ${FLECK_CI_SHARD_INDEX+x} || ${FLECK_CI_SHARD_GRAPH+x} ||
  ${FLECK_CI_SHARD_RECEIPT+x} ]]; then
  ci_shard=1
  readonly ci_shard_index="${FLECK_CI_SHARD_INDEX:-}"
  readonly ci_shard_graph="${FLECK_CI_SHARD_GRAPH:-}"
  readonly ci_shard_receipt="${FLECK_CI_SHARD_RECEIPT:-}"
  if [[ ! "$ci_shard_index" =~ ^[0-4]$ ||
    ! "$ci_shard_graph" =~ ^(ordinary|repeat|enhanced)$ ||
    "$ci_shard_receipt" != /*.json || "$ci_shard_receipt" == *$'\n'* ||
    "$ci_shard_receipt" == *$'\r'* || -e "$ci_shard_receipt" || -L "$ci_shard_receipt" ]]; then
    printf '%s\n' 'error: CI sharding requires an index from 0 to 4, a named graph, and a new absolute JSON receipt path' >&2
    exit 2
  fi
  if (( target_selected )) ||
    [[ "$identifier_regex" != '^.+$' || -z "$preflight_regex" ||
      ${FLECK_PERF_RUN+x} || ${FLECK_PERF_PREBUILT_RECEIPT+x} ||
      ( "$ci_shard_graph" = enhanced && "${FLECK_ENHANCED_CANDIDATE:-}" != 1 ) ||
      ( "$ci_shard_graph" != enhanced && "${FLECK_ENHANCED_CANDIDATE:-}" = 1 ) ]]; then
    printf '%s\n' 'error: CI sharding requires its matching full test graph and native preflight, without a target or performance mode' >&2
    exit 2
  fi
fi
readonly ci_shard
prebuilt_mode=0
prebuilt_receipt=''
prebuilt_configuration_set=0
if [[ ${FLECK_TEST_SWIFT_CONFIGURATION+x} ]]; then
  prebuilt_configuration_set=1
fi
if [[ ${FLECK_PERF_PREBUILT_RECEIPT+x} ]]; then
  prebuilt_mode=1
  prebuilt_receipt="$FLECK_PERF_PREBUILT_RECEIPT"
  if [[ -z "$prebuilt_receipt" || "$prebuilt_receipt" != /*.json ||
    "$prebuilt_receipt" == *$'\n'* || "$prebuilt_receipt" == *$'\r'* ]]; then
    printf '%s\n' 'error: FLECK_PERF_PREBUILT_RECEIPT must be an absolute JSON path' >&2
    exit 2
  fi
  if (( ! prebuilt_configuration_set )) ||
    [[ "${FLECK_PERF_RUN:-}" != 1 || "$test_target" != FleckPerformanceTests ||
      "${FLECK_TEST_SWIFT_BUILD_SYSTEM:-}" != swiftbuild ||
      ( "${FLECK_TEST_SWIFT_CONFIGURATION:-}" != debug &&
        "${FLECK_TEST_SWIFT_CONFIGURATION:-}" != release ) ||
      "$scratch_path" != '' || "${FLECK_ENHANCED_CANDIDATE:-}" = 1 ||
      "${FLECK_BUILD_WITHOUT_SPARKLE:-}" = 1 ]]; then
    printf '%s\n' 'error: prebuilt performance receipt requires the ordinary explicit FleckPerformanceTests configuration' >&2
    exit 2
  fi
fi
readonly prebuilt_mode prebuilt_receipt
readonly host_source="$package_root/Tests/Support/AppKitTestMain.swift"

[[ "$(/usr/bin/uname -s)" = Darwin ]] || {
  printf '%s\n' 'error: the AppKit Swift test host requires macOS' >&2
  exit 1
}
[[ -f "$host_source" && ! -L "$host_source" ]] || {
  printf 'error: AppKit Swift test host source is missing or unsafe: %s\n' \
    "$host_source" >&2
  exit 1
}

xcrun_path="$(command -v xcrun || true)"
[[ -n "$xcrun_path" && -x "$xcrun_path" ]] || {
  printf '%s\n' 'error: xcrun is required to build the AppKit Swift test host' >&2
  exit 1
}

set +e
sdk_path="$("$xcrun_path" --sdk macosx --show-sdk-path)"
sdk_status=$?
platform_path="$("$xcrun_path" --sdk macosx --show-sdk-platform-path)"
platform_status=$?
swiftc_path="$("$xcrun_path" --sdk macosx --find swiftc)"
swiftc_status=$?
set -e
if (( sdk_status != 0 || platform_status != 0 || swiftc_status != 0 )) ||
  [[ ! -d "$sdk_path" || ! -d "$platform_path" || ! -x "$swiftc_path" ]]; then
  printf '%s\n' 'error: failed to resolve the selected macOS SDK and Swift compiler' >&2
  exit 1
fi
readonly sdk_path platform_path swiftc_path
if ! sdk_version="$(/usr/bin/plutil -extract Version raw -o - "$sdk_path/SDKSettings.plist")" ||
  [[ ! "$sdk_version" =~ ^[0-9]+([.][0-9]+)*$ ]]; then
  printf 'error: failed to resolve the selected macOS SDK version from %s/SDKSettings.plist\n' \
    "$sdk_path" >&2
  exit 1
fi
if ! target_info="$("$swiftc_path" -print-target-info -sdk "$sdk_path")"; then
  printf '%s\n' 'error: failed to resolve the selected Swift compiler target information' >&2
  exit 1
fi
if ! target_triple="$(printf '%s\n' "$target_info" | \
  /usr/bin/plutil -extract target.triple raw -o - -)"; then
  printf '%s\n' 'error: failed to resolve the selected Swift compiler target triple' >&2
  exit 1
fi
macos_target_pattern='^[^-]+-apple-macosx[0-9]+([.][0-9]+)+$'
if [[ ! "$target_triple" =~ $macos_target_pattern ]]; then
  printf 'error: selected Swift compiler reported an unsupported macOS target triple: %s\n' \
    "$target_triple" >&2
  exit 1
fi
deployment_target="${target_triple##*-apple-macosx}"
readonly sdk_version deployment_target
readonly framework_path="$platform_path/Developer/Library/Frameworks"
[[ -d "$framework_path/Testing.framework" ]] || {
  printf 'error: selected macOS platform has no Testing framework: %s\n' \
    "$framework_path/Testing.framework" >&2
  exit 1
}

readonly open_path="${FLECK_TEST_APPKIT_OPEN_PATH:-/usr/bin/open}"
readonly sample_path="${FLECK_TEST_APPKIT_SAMPLE_PATH:-/usr/bin/sample}"
readonly codesign_path="${FLECK_TEST_APPKIT_CODESIGN_PATH:-/usr/bin/codesign}"
readonly host_watchdog_seconds="${FLECK_TEST_APPKIT_WATCHDOG_SECONDS:-2700}"
if [[ ! -x "$open_path" || ! -x "$sample_path" || ! -x "$codesign_path" ]]; then
  printf '%s\n' 'error: LaunchServices, process sampling, and code-signing tools are required' >&2
  exit 1
fi
if [[ ! "$host_watchdog_seconds" =~ ^[1-9][0-9]{0,3}$ ]] ||
  (( host_watchdog_seconds > 4800 )); then
  printf '%s\n' 'error: AppKit test host watchdog interval must be between 1 and 4800 seconds' >&2
  exit 1
fi

state_dir="$(mktemp -d "${TMPDIR:-/tmp}/fleck-appkit-test-host.XXXXXX")"
state_dir="$(cd -- "$state_dir" && pwd -P)"
readonly state_dir
readonly expected_host_app="$state_dir/AppKitTestHost.app"
readonly expected_host_contents="$expected_host_app/Contents"
readonly expected_host_binary="$expected_host_contents/MacOS/AppKitTestHost"
readonly expected_host_resource_root="$expected_host_contents/Resources"
readonly expected_host_resource_bundle="$expected_host_resource_root/Fleck_FleckApp.bundle"
readonly candidate_resource_names=(
  EnhancedModelManifest.json
  GemmaCleanupModelManifest.json
  GemmaCleanupNotice.md
  ThirdPartyNotices.md
)
candidate_graph_selected=0
if [[ "${FLECK_ENHANCED_CANDIDATE:-}" = 1 ]]; then
  candidate_graph_selected=1
fi
host_app="$expected_host_app"
host_binary="$expected_host_binary"
readonly host_environment_names=(
  HOME TMPDIR PATH LANG LC_ALL LC_CTYPE
  AGENT_ACTIVITY_CAPTURE_DIR FLECK_AGENT_ACTIVITY_CAPTURE_DIR
  FLECK_AGENT_ACTIVITY_CAPTURE_PREFIX FLECK_CONTROL_FOCUS_CAPTURE_DIR
  FLECK_DICTATION_BANNER_CAPTURE_DIR FLECK_DICTIONARY_SETTINGS_CAPTURE_DIR
  FLECK_DICTIONARY_SETTINGS_FAILURE_DIR
  FLECK_EDITOR_EVIDENCE_DIR FLECK_ENHANCED_CANDIDATE
  FLECK_ERROR_V3_CAPTURE_DIRECTORY
  FLECK_PERF_BASELINE_RECEIPT FLECK_PERF_BUILD_SYSTEM FLECK_PERF_CONFIGURATION FLECK_PERF_RUN
  FLECK_PERF_SWIFT_VERSION
  FLECK_FILE_REFERENCE_EVIDENCE_DIR FLECK_FOLDER_CAPTURE_DIR
  FLECK_FOLDER_NAVIGATOR_DIAGNOSTIC
  FLECK_FONT_PICKER_ALIGNMENT_EVIDENCE_DIRECTORY
  FLECK_FONT_PICKER_EVIDENCE_DIRECTORY FLECK_GLASS_SYNTHETIC_CAPTURE_DIR
  FLECK_NATIVE_CAPTURE_QA
  FLECK_LAYOUT_EVIDENCE_DIR FLECK_MODEL_LIBRARY_VISUAL_CAPTURE_DIRECTORY
  FLECK_PACKET_C_CAPTURE_DIR FLECK_PILL_PAPER_CAPTURE_DIR FLECK_PINNED_CHROME_CAPTURE_PATH
  FLECK_RAIL_CAPTURE_DIR FLECK_SEARCH_TEST_CAPTURE_DIR
  FLECK_SETTINGS_MODELS_CAPTURE_DIR FLECK_SETTINGS_REDUCE_TRANSPARENCY_CAPTURE_DIR
  FLECK_SETTINGS_SIDEBAR_CAPTURE_DIR FLECK_SETTINGS_WINDOW_CAPTURE_DIR
  FLECK_THEME_PICKER_CAPTURE_DIR FLECK_TOOLBAR_WINDOW_CAPTURE
  FLECK_TAB_RESIZE_PERF FLECK_TAB_RESIZE_BASELINE FLECK_TAB_RESIZE_CAPTURES FLECK_TAB_RESIZE_PROFILE_PIPE
  FLECK_WAVEFORM_CAPTURE_DIR UNFILED_CAPTURE_DIR
)
active_open_pid=''
active_watchdog_pid=''
active_completion_path=''
active_claim_path=''
active_host_log_path=''
active_host_pid_path=''
active_host_phase_path=''
active_host_nonce=''

directory_entry_count() {
  local directory="$1" entry count=0
  for entry in "$directory"/* "$directory"/.[!.]* "$directory"/..?*; do
    [[ -e "$entry" || -L "$entry" ]] || continue
    count=$((count + 1))
  done
  printf '%s\n' "$count"
}

verify_configured_host_resources() {
  local configured_contents="$1"
  local configured_resource_root="$configured_contents/Resources"
  local configured_resource_bundle="$configured_resource_root/Fleck_FleckApp.bundle"
  local resource_name

  if (( ! candidate_graph_selected )); then
    if [[ -e "$configured_resource_root" || -L "$configured_resource_root" ]]; then
      printf '%s\n' 'error: configured AppKit test host has unexpected resources for the ordinary test graph' >&2
      return 1
    fi
    return 0
  fi

  if [[ ! -d "$configured_resource_root" || -L "$configured_resource_root" ||
    ! -d "$configured_resource_bundle" || -L "$configured_resource_bundle" ]]; then
    printf '%s\n' 'error: configured AppKit test host candidate resources are missing or unsafe' >&2
    return 1
  fi
  if [[ "$(directory_entry_count "$configured_resource_root")" != 1 ||
    "$(directory_entry_count "$configured_resource_bundle")" != "${#candidate_resource_names[@]}" ]]; then
    printf '%s\n' 'error: configured AppKit test host candidate resources do not match the current build' >&2
    return 1
  fi
  for resource_name in "${candidate_resource_names[@]}"; do
    if [[ ! -f "$configured_resource_bundle/$resource_name" ||
      -L "$configured_resource_bundle/$resource_name" ]] ||
      ! /usr/bin/cmp -s "$expected_host_resource_bundle/$resource_name" \
        "$configured_resource_bundle/$resource_name"; then
      printf 'error: configured AppKit test host candidate resource does not match the current build: %s\n' \
        "$resource_name" >&2
      return 1
    fi
  done
}

read_owned_host_pid() {
  [[ -f "$active_host_pid_path" && ! -L "$active_host_pid_path" ]] || return 1
  local nonce pid extra
  IFS=$'\t' read -r nonce pid extra < "$active_host_pid_path" || return 1
  [[ "$nonce" = "$active_host_nonce" && "$pid" =~ ^[1-9][0-9]*$ && -z "$extra" ]] ||
    return 1
  printf '%s\n' "$pid"
}

owned_host_is_running() {
  local pid="$1"
  /bin/kill -0 "$pid" 2>/dev/null || return 1
  local process_state process_command
  process_state="$(/bin/ps -p "$pid" -o stat= 2>/dev/null | /usr/bin/tr -d '[:space:]' || true)"
  [[ -n "$process_state" && "$process_state" != *Z* ]] || return 1
  process_command="$(/bin/ps -p "$pid" -o command= 2>/dev/null || true)"
  [[ "$process_command" == *"$host_binary"* ]]
}

capture_and_terminate_owned_host() {
  local reason="$1"
  [[ -n "$active_host_pid_path" ]] || return 0
  /bin/mkdir "$active_claim_path/claimed" 2>/dev/null || return 0

  local pid phase
  if ! pid="$(read_owned_host_pid)"; then
    printf 'error: could not verify the owned AppKit host PID during %s\n' \
      "$reason" >&2
    return 1
  fi
  if ! owned_host_is_running "$pid"; then
    return 0
  fi

  phase='unknown'
  if [[ -f "$active_host_phase_path" && ! -L "$active_host_phase_path" ]]; then
    phase="$(/bin/cat "$active_host_phase_path" 2>/dev/null || printf '%s' unknown)"
  fi
  printf 'error: AppKit test host %s; last phase: %s; owned PID: %s\n' \
    "$reason" "$phase" "$pid" >&2
  if "$sample_path" "$pid" 1 1 -mayDie -file "$active_claim_path/stack" \
    >/dev/null 2>&1; then
    /bin/cat "$active_claim_path/stack" >&2 2>/dev/null || true
  else
    printf '%s\n' 'error: failed to capture the AppKit test host stack' >&2
  fi
  if [[ -f "$active_host_log_path" && ! -L "$active_host_log_path" ]]; then
    printf '%s\n' '--- last AppKit test host output ---' >&2
    /usr/bin/tail -n 25 "$active_host_log_path" >&2 || true
  fi

  /bin/kill -TERM "$pid" 2>/dev/null || true
  for _ in {1..20}; do
    owned_host_is_running "$pid" || return 0
    /bin/sleep 0.1
  done
  if owned_host_is_running "$pid"; then
    /bin/kill -KILL "$pid" 2>/dev/null || true
  fi
}

ci_owned_host_state() {
  local pid
  [[ -n "$active_host_pid_path" ]] || { printf '%s' none; return 0; }
  pid="$(read_owned_host_pid 2>/dev/null)" || { printf '%s' unverified; return 0; }
  if owned_host_is_running "$pid"; then printf '%s' yes; else printf '%s' no; fi
}

ci_lifecycle_fields() {
  local load_1m windowserver_pid loginwindow_pid
  load_1m="$(/usr/sbin/sysctl -n vm.loadavg 2>/dev/null | /usr/bin/awk '{ print $2 }')" ||
    load_1m=''
  windowserver_pid="$(/usr/bin/pgrep -x WindowServer 2>/dev/null | /usr/bin/head -n 1)" ||
    windowserver_pid=''
  loginwindow_pid="$(/usr/bin/pgrep -x loginwindow 2>/dev/null | /usr/bin/head -n 1)" ||
    loginwindow_pid=''
  printf 'load_1m=%s windowserver_pid=%s loginwindow_pid=%s' \
    "${load_1m:-unavailable}" "${windowserver_pid:-none}" "${loginwindow_pid:-none}"
}

terminate_open_child() {
  local pid="$1"
  /bin/kill -0 "$pid" 2>/dev/null || return 0
  /bin/kill -TERM "$pid" 2>/dev/null || true
  for _ in {1..20}; do
    /bin/kill -0 "$pid" 2>/dev/null || return 0
    /bin/sleep 0.1
  done
  /bin/kill -KILL "$pid" 2>/dev/null || true
}

watch_host() {
  local open_pid="$1"
  local mode="$2"
  local started_seconds="$SECONDS"
  local next_report="$SECONDS"
  local pid rss output_bytes memory_free_percent swap_used_mib
  local stream_host_log=0 line partial_line=''
  local poll_delay
  local brief_polls=1
  trap '' HUP INT TERM
  if [[ "${GITHUB_ACTIONS:-}" = true && ( "$mode" = run || "$mode" = shard-* ) ]] &&
    exec 4< "$active_host_log_path"; then
    stream_host_log=1
  fi
  while (( SECONDS - started_seconds < host_watchdog_seconds )); do
    [[ -e "$active_completion_path" ]] && return 0
    /bin/kill -0 "$open_pid" 2>/dev/null || return 0
    if (( stream_host_log )); then
      while IFS= read -r line <&4; do
        printf 'AppKit live: %s%s\n' "$partial_line" "$line" >&3 || true
        partial_line=''
      done
      partial_line+="$line"
    fi
    if [[ "${GITHUB_ACTIONS:-}" = true && ( "$mode" = run || "$mode" = shard-* ) ]] &&
      (( SECONDS >= next_report )); then
      rss=unavailable
      if pid="$(read_owned_host_pid)" && owned_host_is_running "$pid"; then
        rss="$(/bin/ps -p "$pid" -o rss= 2>/dev/null | /usr/bin/tr -d '[:space:]')" ||
          rss=unavailable
      fi
      output_bytes="$(/usr/bin/stat -f '%z' "$active_host_log_path" 2>/dev/null)" ||
        output_bytes=unavailable
      memory_free_percent="$(/usr/bin/memory_pressure -Q 2>/dev/null |
        /usr/bin/sed -nE 's/^System-wide memory free percentage: ([0-9]+)%$/\1/p')" ||
        memory_free_percent=''
      swap_used_mib="$(/usr/sbin/sysctl -n vm.swapusage 2>/dev/null |
        /usr/bin/sed -nE 's/.*used = ([0-9]+)(\.[0-9]+)?M.*/\1/p')" || swap_used_mib=''
      printf 'AppKit CI progress: elapsed=%ss host_rss_kib=%s output_bytes=%s memory_free_percent=%s swap_used_mib=%s %s\n' \
        "$((SECONDS - started_seconds))" "${rss:-unavailable}" "$output_bytes" \
        "${memory_free_percent:-unavailable}" "${swap_used_mib:-unavailable}" \
        "$(ci_lifecycle_fields)" >&3 || true
      next_report=$((SECONDS + 60))
    fi
    if (( brief_polls )); then
      brief_polls=0
      for poll_delay in 0.1 0.2 0.3 0.4; do
        /bin/sleep "$poll_delay"
        [[ -e "$active_completion_path" ]] && return 0
        /bin/kill -0 "$open_pid" 2>/dev/null || return 0
      done
    else
      /bin/sleep 1
    fi
  done
  [[ -e "$active_completion_path" ]] && return 0
  : > "$active_claim_path/timeout"
  capture_and_terminate_owned_host "exceeded the ${host_watchdog_seconds}s watchdog" || true
  terminate_open_child "$open_pid"
}

finish_active_run() {
  [[ -n "$active_completion_path" ]] || return 0
  local pid
  if [[ -n "$active_host_pid_path" ]] &&
    pid="$(read_owned_host_pid 2>/dev/null)" && owned_host_is_running "$pid"; then
    capture_and_terminate_owned_host 'was interrupted' || true
  fi
  if [[ ! -e "$active_completion_path" ]]; then
    : > "$active_completion_path"
  fi
  if [[ -n "$active_open_pid" ]]; then
    terminate_open_child "$active_open_pid"
    wait "$active_open_pid" 2>/dev/null || true
  fi
  if [[ -n "$active_watchdog_pid" ]]; then
    wait "$active_watchdog_pid" 2>/dev/null || true
  fi
  active_open_pid=''
  active_watchdog_pid=''
  active_completion_path=''
  active_claim_path=''
}

cleanup() {
  local status=$?
  trap - EXIT HUP INT TERM
  set +e
  finish_active_run
  /bin/rm -rf -- "$state_dir"
  exec 8>&-
  exit "$status"
}

handle_signal() {
  local status="$1"
  {
    printf 'error: interrupted while running the AppKit test host (status %s)\n' \
      "$status" >&2
    if [[ "${GITHUB_ACTIONS:-}" = true ]]; then
      printf 'AppKit CI signal: utc=%s status=%s host_running=%s %s\n' \
        "$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')" "$status" "$(ci_owned_host_state)" \
        "$(ci_lifecycle_fields)" >&2 || true
    fi
    finish_active_run
  } 1>&8 2>&8
  exit "$status"
}

exec 8>&2
trap cleanup EXIT
trap 'handle_signal 129' HUP
trap 'handle_signal 130' INT
trap 'handle_signal 143' TERM

hosted_backlinks_ci() {
  (( ! target_selected )) || return 1
  [[ "${GITHUB_ACTIONS:-}" = true && "${GITHUB_REPOSITORY_ID:-}" = 1310071245 &&
    "${FLECK_NATIVE_CAPTURE_QA:-}" = 0 &&
    "$open_path" = /usr/bin/open && "$codesign_path" = /usr/bin/codesign &&
    ! ${FLECK_TEST_APPKIT_HOST_APP_PATH+x} ]] || return 1
  case "${GITHUB_EVENT_NAME:-}" in
    push|merge_group|workflow_dispatch) return 0 ;;
    pull_request)
      python3 -c 'import json, sys; repo_id = json.load(open(sys.argv[1]))["pull_request"]["head"]["repo"]["id"]; sys.exit(type(repo_id) is not int or repo_id != int(sys.argv[2]))' \
        "${GITHUB_EVENT_PATH:-}" "$GITHUB_REPOSITORY_ID" 2>/dev/null
      ;;
    *) return 1 ;;
  esac
}

if (( ci_shard )) &&
  { [[ "${FLECK_CI_PARALLEL_TRIAL:-}" != 1 ||
    ( "${GITHUB_EVENT_NAME:-}" != pull_request && "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ) ]] ||
    ! hosted_backlinks_ci; }; then
  printf '%s\n' 'error: CI sharding requires an opted-in hosted workflow dispatch or same-repository pull request with a fresh AppKit host' >&2
  exit 2
fi

readonly vocabulary_diagnostic_selector='^FleckAppTests[.].*(PromptsAre|RoutesTheShared|OneTeaching|ModelSourcesUse|SharedSettingsHeader|ToolbarUsesPadded|StarStaysVisible|EightNamed|FocusAndGlass).*$'
readonly vocabulary_isolation_selector='^FleckAppTests[.]vocabularyIsolationHostPreflight[(][)]$'
vocabulary_diagnostic=0
if [[ ( "$identifier_regex" = "$vocabulary_diagnostic_selector" ||
    "$identifier_regex" = "$vocabulary_isolation_selector" ) &&
  "${FLECK_TEST_SELECTOR:-}" = "$identifier_regex" &&
  "${GITHUB_EVENT_NAME:-}" = workflow_dispatch ]] && hosted_backlinks_ci; then
  vocabulary_diagnostic=1
fi

launch_host() {
  local mode="$1"
  shift
  local stage_nonce stage_root configuration_path receipt_path pid_path phase_path
  local host_log_path open_log_path completion_path claim_path
  local open_status watchdog_status receipt_nonce receipt_pid receipt_status receipt_extra
  local host_pid

  stage_nonce="$(/usr/bin/uuidgen | /usr/bin/tr -d '\r\n')"
  [[ "$stage_nonce" =~ ^[[:xdigit:]-]{36}$ ]] || {
    printf '%s\n' 'error: failed to generate AppKit host invocation nonce' >&2
    return 1
  }
  stage_root="$state_dir/$mode"
  /bin/mkdir -m 700 "$stage_root"
  configuration_path="$stage_root/host-configuration"
  receipt_path="$stage_root/completion-receipt"
  pid_path="$stage_root/host-process"
  phase_path="$stage_root/host-phase"
  host_log_path="$stage_root/host.log"
  open_log_path="$stage_root/open.log"
  completion_path="$stage_root/complete"
  claim_path="$stage_root/watchdog"
  /bin/mkdir -m 700 "$claim_path"
  : > "$host_log_path"
  : > "$open_log_path"
  {
    printf '%s\0' "$stage_nonce" "$receipt_path" "$pid_path" "$phase_path" \
      "$host_log_path"
  } > "$configuration_path"

  active_completion_path="$completion_path"
  active_claim_path="$claim_path"
  active_host_log_path="$host_log_path"
  active_host_pid_path="$pid_path"
  active_host_phase_path="$phase_path"
  active_host_nonce="$stage_nonce"

  local open_arguments=(-n -W)
  if [[ "$mode" = list || "$mode" = vocabulary-isolation ]]; then
    open_arguments+=(-g)
  fi
  open_arguments+=(-a "$host_app")
  local environment_name
  for environment_name in "${host_environment_names[@]}"; do
    if (( vocabulary_diagnostic )) && [[ "$environment_name" = TMPDIR ]]; then
      continue
    fi
    if [[ ${!environment_name+x} ]]; then
      open_arguments+=(--env "$environment_name=${!environment_name}")
    fi
  done
  if (( vocabulary_diagnostic )); then
    local fixture_home="$stage_root/settings-home"
    local fixture_temp="$stage_root/settings-temp"
    /bin/mkdir -m 700 "$fixture_home" "$fixture_temp"
    open_arguments+=(--env "CFFIXED_USER_HOME=$fixture_home" --env "TMPDIR=$fixture_temp")
  fi
  local backlinks_project="$package_root/Tests/BacklinksPointerQualification/FleckPointerControl.xcodeproj"
  if [[ "$mode" = backlinks || ( "$mode" = run &&
    "$identifier_regex" = "$backlinks_selector" &&
    "${GITHUB_EVENT_NAME:-}" = workflow_dispatch &&
    "${FLECK_TEST_SELECTOR:-}" = "$backlinks_selector" ) ]] && hosted_backlinks_ci; then
    if [[ ! -f "$backlinks_project/project.pbxproj" ]]; then
      printf '%s\n' 'error: missing the XCTest companion for hosted Backlinks coverage' >&2
      return 1
    fi
    open_arguments+=(--env "FLECK_BACKLINKS_XCUI_PROJECT=$backlinks_project")
  fi
  if [[ "$mode" = vocabulary-isolation ]]; then
    open_arguments+=(--args --vocabulary-isolation-only --host-config "$configuration_path")
  else
    open_arguments+=(--args "$bundle_binary" "$@" --host-config "$configuration_path")
  fi

  "$open_path" "${open_arguments[@]}" 8>&- > "$open_log_path" 2>&1 &
  active_open_pid=$!
  watch_host "$active_open_pid" "$mode" 3>&8 8>&- &
  active_watchdog_pid=$!

  set +e
  wait "$active_open_pid"
  open_status=$?
  set -e
  active_open_pid=''
  : > "$completion_path"
  set +e
  wait "$active_watchdog_pid"
  watchdog_status=$?
  set -e
  active_watchdog_pid=''

  if [[ -s "$open_log_path" ]]; then
    if [[ "$mode" != vocabulary-isolation ]]; then
      /bin/cat "$open_log_path" >&2 || return 1
    fi
  fi
  if [[ -f "$host_log_path" && ! -L "$host_log_path" ]]; then
    if [[ "$mode" = list ]] && (( open_status != 0 )); then
      /bin/cat "$host_log_path" >&2 || return 1
    else
      /bin/cat "$host_log_path" || return 1
    fi
  fi
  if [[ -e "$claim_path/timeout" ]]; then
    printf '%s\n' 'error: AppKit test host watchdog terminated the owned host' >&2
    return 124
  fi
  if (( watchdog_status != 0 )); then
    printf '%s\n' 'error: AppKit test host watchdog failed' >&2
    return 1
  fi
  if (( open_status != 0 )); then
    printf 'error: /usr/bin/open -W returned status %s\n' "$open_status" >&2
    return "$open_status"
  fi

  if ! host_pid="$(read_owned_host_pid)"; then
    printf '%s\n' 'error: AppKit test host did not write a valid owned-process marker' >&2
    return 1
  fi
  if owned_host_is_running "$host_pid"; then
    printf 'error: /usr/bin/open -W returned while owned AppKit test host PID %s was still running\n' \
      "$host_pid" >&2
    return 1
  fi
  if [[ ! -f "$receipt_path" || -L "$receipt_path" ]]; then
    printf '%s\n' 'error: AppKit test host completion receipt is missing' >&2
    return 1
  fi
  IFS=$'\t' read -r receipt_nonce receipt_pid receipt_status receipt_extra \
    < "$receipt_path" || {
    printf '%s\n' 'error: AppKit test host completion receipt is unreadable' >&2
    return 1
  }
  if [[ "$receipt_nonce" != "$stage_nonce" || "$receipt_pid" != "$host_pid" ||
    ! $receipt_status =~ ^[0-9]{1,3}$ || -n "$receipt_extra" ]]; then
    printf '%s\n' 'error: AppKit test host completion receipt does not match this invocation' >&2
    return 1
  fi
  if (( receipt_status > 255 )); then
    printf '%s\n' 'error: AppKit test host returned an invalid Swift Testing status' >&2
    return 1
  fi
  if (( receipt_status != 0 )); then
    printf 'error: Swift Testing returned status %s\n' "$receipt_status" >&2
    return "$receipt_status"
  fi

  active_host_log_path=''
  active_host_pid_path=''
  active_host_phase_path=''
  active_host_nonce=''
}

build_signed_host() {
  /bin/mkdir -p "$expected_host_contents/MacOS"
  cat > "$expected_host_contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDisplayName</key>
  <string>Fleck Swift Test Host</string>
  <key>CFBundleExecutable</key>
  <string>AppKitTestHost</string>
  <key>CFBundleIdentifier</key>
  <string>com.harryjin.fleck.tests.appkit-host</string>
  <key>CFBundleName</key>
  <string>Fleck Swift Test Host</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSBackgroundOnly</key>
  <false/>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <false/>
  <key>NSPrincipalClass</key>
  <string>AppKitTestProbeApplication</string>
</dict>
</plist>
PLIST
  if (( candidate_graph_selected )); then
    /bin/mkdir -p "$expected_host_resource_bundle"
    for resource_name in "${candidate_resource_names[@]}"; do
      /bin/cp "$candidate_resource_bundle/$resource_name" \
        "$expected_host_resource_bundle/$resource_name"
      if ! /usr/bin/cmp -s "$candidate_resource_bundle/$resource_name" \
        "$expected_host_resource_bundle/$resource_name"; then
        printf 'error: copied candidate SwiftPM App resource does not match its build output: %s\n' \
          "$resource_name" >&2
        exit 1
      fi
    done
  fi
  host_sources=("$host_source")
  if (( vocabulary_diagnostic )); then
    /usr/bin/xcrun --sdk macosx clang -Werror -c "$package_root/Tests/Support/VocabularyDiagnosticSandbox.c" \
      -o "$state_dir/vocabulary-diagnostic-sandbox.o"
    host_sources+=(-D FLECK_VOCABULARY_DIAGNOSTIC "$state_dir/vocabulary-diagnostic-sandbox.o")
  fi
  set +e
  "$swiftc_path" -parse-as-library -sdk "$sdk_path" -F "$framework_path" \
    -framework AppKit -framework Testing \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$deployment_target" \
    -Xlinker "$sdk_version" \
    -Xlinker -rpath -Xlinker "$framework_path" \
    -Xlinker -rpath -Xlinker "$platform_path/Developer/usr/lib" \
    "${host_sources[@]}" -o "$expected_host_binary"
  host_build_status=$?
  set -e
  (( host_build_status == 0 )) || exit "$host_build_status"
  [[ -x "$expected_host_binary" && ! -L "$expected_host_binary" ]] || {
    printf '%s\n' 'error: Swift compiler did not produce the AppKit Swift test host' >&2
    exit 1
  }
  if (
    if (( vocabulary_diagnostic )); then
      exec > "$state_dir/host-sign.log" 2>&1
    fi
    "$codesign_path" --force --deep --sign - "$expected_host_app"
  ); then
    :
  else
    sign_status=$?
    printf '%s\n' 'error: failed to ad-hoc sign the temporary AppKit test host' >&2
    exit "$sign_status"
  fi
  if (( vocabulary_diagnostic )); then
    if "$codesign_path" --verify --deep --strict "$expected_host_app" \
      > "$state_dir/host-verify.log" 2>&1; then
      printf '%s\n' 'Vocabulary diagnostic host passed strict signature verification.'
    else
      verify_status=$?
      printf '%s\n' 'error: temporary AppKit test host failed strict signature verification' >&2
      exit "$verify_status"
    fi
  else
    if "$codesign_path" --verify --deep --strict --verbose=2 "$expected_host_app"; then
      :
    else
      verify_status=$?
      printf '%s\n' 'error: temporary AppKit test host failed strict signature verification' >&2
      exit "$verify_status"
    fi
  fi
}

if (( vocabulary_diagnostic )); then
  if (( candidate_graph_selected )) || [[ ${FLECK_TEST_APPKIT_HOST_APP_PATH+x} ]]; then
    printf '%s\n' 'error: Vocabulary diagnostic requires the freshly signed ordinary host' >&2
    exit 2
  fi
  build_signed_host
  launch_host vocabulary-isolation
  if [[ "$identifier_regex" = "$vocabulary_isolation_selector" ]]; then
    exit 0
  fi
fi

if (( target_selected )); then
  build_arguments=(build --target "$test_target" --disable-automatic-resolution)
  bin_arguments=(build --show-bin-path --target "$test_target" --disable-automatic-resolution)
else
  build_arguments=(build --build-tests --disable-automatic-resolution)
  bin_arguments=(build --show-bin-path --disable-automatic-resolution)
fi
if [[ -n "${FLECK_TEST_SWIFT_BUILD_SYSTEM:-}" ]]; then
  case "$FLECK_TEST_SWIFT_BUILD_SYSTEM" in
    native|swiftbuild|xcode) ;;
    *)
      printf '%s\n' 'error: unsupported FLECK_TEST_SWIFT_BUILD_SYSTEM' >&2
      exit 2
      ;;
  esac
  build_arguments+=(--build-system "$FLECK_TEST_SWIFT_BUILD_SYSTEM")
  bin_arguments+=(--build-system "$FLECK_TEST_SWIFT_BUILD_SYSTEM")
fi
if [[ ${FLECK_TEST_SWIFT_CONFIGURATION+x} ]]; then
  case "$FLECK_TEST_SWIFT_CONFIGURATION" in
    debug|release) test_configuration="$FLECK_TEST_SWIFT_CONFIGURATION" ;;
    *)
      printf '%s\n' 'error: FLECK_TEST_SWIFT_CONFIGURATION must be debug or release' >&2
      exit 2
      ;;
  esac
  build_arguments+=(--configuration "$test_configuration")
  bin_arguments+=(--configuration "$test_configuration")
else
  test_configuration=debug
fi
readonly test_configuration
if [[ ${FLECK_PERF_RUN+x} ]]; then
  export FLECK_PERF_CONFIGURATION="$test_configuration"
  export FLECK_PERF_BUILD_SYSTEM="${FLECK_TEST_SWIFT_BUILD_SYSTEM:-default}"
fi
if [[ -n "$scratch_path" ]]; then
  build_arguments+=(--scratch-path "$scratch_path")
  bin_arguments+=(--scratch-path "$scratch_path")
fi
if (( target_selected )); then
  build_arguments+=(-Xswiftc -enable-testing)
  bin_arguments+=(-Xswiftc -enable-testing)
fi
if (( ci_shard )) && [[ "${FLECK_CI_SWIFT_CAS:-0}" = 1 ]]; then
  readonly compiler_cache="${RUNNER_TEMP:?}/fleck-swift-cas"
  if [[ "$compiler_cache" != /* || -L "$compiler_cache" ]]; then
    printf '%s\n' 'error: invalid trial compiler cache directory' >&2
    exit 2
  fi
  /bin/mkdir -p "$compiler_cache"
  build_arguments+=(-Xswiftc -explicit-module-build -Xswiftc -cache-compile-job
    -Xswiftc -cas-path -Xswiftc "$compiler_cache" -Xswiftc -Rcache-compile-job)
fi

if (( prebuilt_mode )); then
  if ! swift_version_output="$(swift --version)"; then
    printf '%s\n' 'error: failed to resolve the current Swift version for the prebuilt performance receipt' >&2
    exit 1
  fi
  swift_version="${swift_version_output%%$'\n'*}"
  if [[ -z "$swift_version" ]]; then
    printf '%s\n' 'error: failed to resolve the current Swift version for the prebuilt performance receipt' >&2
    exit 1
  fi
  if ! bin_path="$(python3 -B "$script_dir/validate-perf-prebuilt.py" \
    --receipt "$prebuilt_receipt" \
    --package-root "$package_root" \
    --configuration "$test_configuration" \
    --swift-version "$swift_version" \
    --sdk-version "$sdk_version" \
    --scratch-path "$scratch_path")"; then
    printf '%s\n' 'error: prebuilt performance receipt validation failed' >&2
    exit 1
  fi
else
  build_start="$SECONDS"
  set +e
  (
    cd "$package_root" || exit 1
    if (( ci_shard )) && [[ "${FLECK_CI_SWIFT_CAS:-0}" = 1 ]]; then
      swift "${build_arguments[@]}" 2>&1 | /usr/bin/tee "$state_dir/build.log"
    else
      swift "${build_arguments[@]}"
    fi
  )
  build_status=$?
  set -e
  (( build_status == 0 )) || exit "$build_status"
  if (( ci_shard )); then
    printf 'Swift test build: %ss (graph=%s, shard=%s, compiler cache requested=%s)\n' \
      "$((SECONDS - build_start))" "$ci_shard_graph" "$ci_shard_index" \
      "${FLECK_CI_SWIFT_CAS:-0}" >> "$GITHUB_STEP_SUMMARY"
    if [[ -f "$state_dir/build.log" ]]; then
      /usr/bin/awk '
        /remark:/ && /cache hit/ { hits++ }
        /remark:/ && /cache miss/ { misses++ }
        END { printf "Compiler remarks observed: %d hits, %d misses\n", hits, misses }
      ' "$state_dir/build.log" >> "$GITHUB_STEP_SUMMARY"
    fi
  fi

  set +e
  bin_path="$({
    cd "$package_root"
    swift "${bin_arguments[@]}"
  })"
  bin_status=$?
  set -e
  (( bin_status == 0 )) || exit "$bin_status"
fi
if [[ "$bin_path" != /* || ! -d "$bin_path" || -L "$bin_path" || "$bin_path" == *$'\n'* ]]; then
  printf 'error: SwiftPM returned an invalid test binary path: %s\n' "$bin_path" >&2
  exit 1
fi
readonly bin_path

readonly candidate_resource_bundle_root="$bin_path/Fleck_FleckApp.bundle"
candidate_resource_bundle="$candidate_resource_bundle_root"
if (( candidate_graph_selected )); then
  if [[ ! -d "$candidate_resource_bundle_root" || -L "$candidate_resource_bundle_root" ]]; then
    printf '%s\n' 'error: candidate SwiftPM App resource bundle is missing or unsafe' >&2
    exit 1
  fi
  if [[ "$(directory_entry_count "$candidate_resource_bundle_root")" = 1 &&
    -d "$candidate_resource_bundle_root/Contents" &&
    ! -L "$candidate_resource_bundle_root/Contents" &&
    -d "$candidate_resource_bundle_root/Contents/Resources" &&
    ! -L "$candidate_resource_bundle_root/Contents/Resources" ]]; then
    candidate_resource_bundle="$candidate_resource_bundle_root/Contents/Resources"
  fi
  if [[ "$(directory_entry_count "$candidate_resource_bundle")" != \
    "${#candidate_resource_names[@]}" ]]; then
    printf '%s\n' 'error: candidate SwiftPM App resource bundle does not contain exactly the expected metadata documents' >&2
    exit 1
  fi
  for resource_name in "${candidate_resource_names[@]}"; do
    if [[ ! -f "$candidate_resource_bundle/$resource_name" ||
      -L "$candidate_resource_bundle/$resource_name" ]]; then
      printf 'error: candidate SwiftPM App resource document is missing or unsafe: %s\n' \
        "$resource_name" >&2
      exit 1
    fi
  done
fi
readonly candidate_resource_bundle

if (( target_selected )); then
  bundle_path="$bin_path/$test_target.xctest"
  if [[ ! -d "$bundle_path" || -L "$bundle_path" ||
    ! -d "$bundle_path/Contents" || -L "$bundle_path/Contents" ||
    ! -d "$bundle_path/Contents/MacOS" || -L "$bundle_path/Contents/MacOS" ]]; then
    printf 'error: freshly built Swift test bundle for target %s is missing or unsafe: %s\n' \
      "$test_target" "$bundle_path" >&2
    exit 1
  fi
  bundle_name="$test_target"
else
  readonly bundle_candidates="$state_dir/test-bundles"
  /usr/bin/find "$bin_path" -maxdepth 1 -type d -name '*.xctest' -print \
    > "$bundle_candidates"
  bundle_count="$(/usr/bin/wc -l < "$bundle_candidates" | /usr/bin/tr -d ' ')"
  if [[ "$bundle_count" != 1 ]]; then
    printf 'error: expected exactly one freshly built Swift test bundle, found %s in %s\n' \
      "$bundle_count" "$bin_path" >&2
    exit 1
  fi
  bundle_path="$(/bin/cat "$bundle_candidates")"
  bundle_name="$(/usr/bin/basename "$bundle_path" .xctest)"
fi
readonly bundle_binary="$bundle_path/Contents/MacOS/$bundle_name"
if [[ ! -f "$bundle_binary" || -L "$bundle_binary" || ! -x "$bundle_binary" ]]; then
  printf 'error: freshly built Swift test bundle has no safe executable: %s\n' \
    "$bundle_binary" >&2
  exit 1
fi

if (( ! vocabulary_diagnostic )); then
  build_signed_host
fi

if [[ ${FLECK_TEST_APPKIT_HOST_APP_PATH+x} ]]; then
  configured_host_app="$FLECK_TEST_APPKIT_HOST_APP_PATH"
  if [[ -z "$configured_host_app" || "$configured_host_app" != /* ||
    "$configured_host_app" != *.app || "$configured_host_app" = *$'\n'* ||
    -L "$configured_host_app" || ! -d "$configured_host_app" ]]; then
    printf 'error: configured AppKit test host path is unsafe or incomplete: %s\n' \
      "$configured_host_app" >&2
    exit 1
  fi
  if ! configured_host_realpath="$(cd "$configured_host_app" 2>/dev/null && pwd -P)" ||
    [[ "$configured_host_realpath" != "$configured_host_app" ]]; then
    printf 'error: configured AppKit test host path is not canonical: %s\n' \
      "$configured_host_app" >&2
    exit 1
  fi
  configured_host_contents="$configured_host_app/Contents"
  configured_host_macos="$configured_host_contents/MacOS"
  configured_host_info="$configured_host_contents/Info.plist"
  configured_host_binary="$configured_host_macos/AppKitTestHost"
  if [[ ! -d "$configured_host_contents" || -L "$configured_host_contents" ||
    ! -d "$configured_host_macos" || -L "$configured_host_macos" ||
    ! -f "$configured_host_info" || -L "$configured_host_info" ||
    ! -f "$configured_host_binary" || ! -x "$configured_host_binary" ||
    -L "$configured_host_binary" ]]; then
    printf 'error: configured AppKit test host path is unsafe or incomplete: %s\n' \
      "$configured_host_app" >&2
    exit 1
  fi
  if ! /usr/bin/cmp -s "$expected_host_binary" "$configured_host_binary"; then
    printf '%s\n' 'error: configured AppKit test host executable does not match the current build' >&2
    exit 1
  fi
  if ! /usr/bin/cmp -s "$expected_host_contents/Info.plist" "$configured_host_info"; then
    printf '%s\n' 'error: configured AppKit test host Info.plist does not match the current build' >&2
    exit 1
  fi
  if ! verify_configured_host_resources "$configured_host_contents"; then
    exit 1
  fi
  if "$codesign_path" --verify --deep --strict --verbose=2 "$configured_host_app"; then
    :
  else
    verify_status=$?
    printf '%s\n' 'error: configured AppKit test host failed strict signature verification' >&2
    exit "$verify_status"
  fi
  host_app="$configured_host_app"
  host_binary="$configured_host_binary"
fi

readonly list_output="$state_dir/test-list"
readonly canonical_output="$state_dir/canonical-test-list"
readonly matches="$state_dir/matches"
readonly test_output="$state_dir/test-output"
readonly completed_backlinks_id="$state_dir/completed-backlinks-id"
completed_backlinks_filter=''
if launch_host list --list-tests > "$list_output"; then
  list_status=0
else
  list_status=$?
fi
if (( list_status != 0 )); then
  /bin/cat "$list_output" >&2 || true
  exit "$list_status"
fi
if [[ "${vocabulary_diagnostic:-0}" = 1 ]]; then
  /usr/bin/grep '^Vocabulary path checks:' "$list_output"
  /usr/bin/grep '^Vocabulary diagnostic verified disposable home and store' "$list_output"
fi

LC_ALL=C /usr/bin/grep -E \
  '^[[:alnum:]_][[:alnum:]_-]*\.[[:alnum:]_][[:alnum:]_.-]*(/[[:alnum:]_][[:alnum:]_.-]*)*\((([[:alpha:]_][[:alnum:]_]*):)*\)$' \
  "$list_output" > "$canonical_output" || true
run_test_selection() {
  local selection_regex="$1"
  local phase="$2"
  local match_status matched_count
  set +e
  /usr/bin/grep -E -- "$selection_regex" "$canonical_output" > "$matches"
  match_status=$?
  set -e
  if (( match_status == 2 )); then
    printf 'error: invalid extended regular expression: %s\n' "$selection_regex" >&2
    exit 2
  fi
  if [[ ! -s "$matches" ]]; then
    printf 'error: test identifier regex matched zero tests: %s\n' \
      "$selection_regex" >&2
    exit 3
  fi

  matched_count="$(/usr/bin/wc -l < "$matches" | /usr/bin/tr -d ' ')"
  if [[ "${vocabulary_diagnostic:-0}" = 1 && "$matched_count" != 9 ]]; then
    printf 'error: the Settings diagnostic must select exactly nine tests\n' >&2
    return 1
  fi
  if [[ "$phase" = backlinks && "$matched_count" != 1 ]]; then
    printf '%s\n' 'error: isolated Backlinks run must match exactly one test' >&2
    exit 3
  fi
  if [[ "$phase" = run && -n "$completed_backlinks_filter" ]]; then
    if ! /usr/bin/grep -Fvx -f "$completed_backlinks_id" "$matches" > "$state_dir/remainder" ||
      [[ "$(/usr/bin/wc -l < "$state_dir/remainder")" -ne $((matched_count - 1)) ]]; then
      printf '%s\n' 'error: test partition must remove exactly the completed Backlinks test' >&2
      exit 3
    fi
    /bin/mv "$state_dir/remainder" "$matches"
    matched_count=$((matched_count - 1))
  fi
  run_matched_tests "$selection_regex" "$phase" "$matched_count"
}

run_matched_tests() {
  local selection_regex="$1"
  local phase="$2"
  local matched_count="$3"
  local identifier run_filter test_status output_status final_output_line
  printf 'matched test count: %s\n' "$matched_count"
  while IFS= read -r identifier; do
    printf 'matched test: %s\n' "$identifier"
  done < "$matches"

  if [[ "$selection_regex" = '^.+$' ]]; then
    run_filter="$selection_regex"
  else
    run_filter="$(/usr/bin/awk '
    function escape_ere(value, result, index_, character) {
      result = ""
      for (index_ = 1; index_ <= length(value); index_++) {
        character = substr(value, index_, 1)
        if (index("\\.^$|()[]*+?{}", character) > 0) {
          result = result "\\" character
        } else {
          result = result character
        }
      }
      return result
    }
    BEGIN { printf "^(" }
    {
      identifier = $0
      if (count++) { printf "|" }
      printf "%s/", escape_ere(identifier)
    }
    END { print ")" }
  ' "$matches")"
  fi

  local host_arguments=(--filter "$run_filter" --no-parallel)
  if [[ "$phase" = run && -n "$completed_backlinks_filter" ]]; then
    host_arguments+=(--skip "$completed_backlinks_filter")
  fi
  if launch_host "$phase" "${host_arguments[@]}" > "$test_output" 2>&1; then
    test_status=0
  else
    test_status=$?
  fi
  if /bin/cat "$test_output"; then
    output_status=0
  else
    output_status=$?
  fi
  (( test_status == 0 )) || exit "$test_status"
  if (( output_status != 0 )); then
    printf '%s\n' 'error: failed to capture Swift test output' >&2
    exit 1
  fi

  final_output_line="$(/usr/bin/awk 'NF { line = $0 } END { print line }' "$test_output")"
  if ! printf '%s\n' "$final_output_line" | LC_ALL=C /usr/bin/grep -Eq \
    '^✔ Test run with [1-9][0-9]* tests? in [0-9]+ suites? passed after [0-9]+(\.[0-9]+)? seconds\.$'; then
    printf '%s\n' \
      'error: Swift test exited successfully without a final non-empty passing test summary' >&2
    exit 1
  fi
  if [[ "$phase" = backlinks || "$phase" = shard-* || ( "$ci_shard" = 1 && "$phase" = preflight ) ||
    ( "$phase" = run && -n "$completed_backlinks_filter" ) ]] &&
    [[ "$final_output_line" != "✔ Test run with $matched_count test in "* &&
      "$final_output_line" != "✔ Test run with $matched_count tests in "* ]]; then
    printf 'error: %s test partition must pass exactly %s tests\n' "$phase" "$matched_count" >&2
    exit 1
  fi
  if [[ "$phase" = backlinks ]]; then
    /bin/cp "$matches" "$completed_backlinks_id"
    completed_backlinks_filter="$run_filter"
  elif [[ "$phase" = shard-* ]]; then
    /bin/cat "$matches" >> "$state_dir/shard-completed"
  fi
}

run_ci_shard() {
  local selected="$state_dir/shard-selected"
  local discovery="$state_dir/shard-discovery"
  local -r max_batch_tests=64 max_filter_bytes=8192
  local batch=1 batch_count=0 filter_size=3 identifier identifier_size
  python3 -B - "$list_output" "$discovery" <<'PY'
from pathlib import Path
import sys

prologue = (
    b"MODELS_CLICK_PROBE_INSTALL class=AppKitTestProbeApplication "
    b"exactPrincipalClass=true beforeTestBundle=true\n"
)
Path(sys.argv[2]).write_bytes(Path(sys.argv[1]).read_bytes().removeprefix(prologue))
PY
  if ! /usr/bin/cmp -s "$canonical_output" "$discovery"; then
    printf '%s\n' 'error: Swift discovery contained output outside the canonical test inventory' >&2
    LC_ALL=C /usr/bin/grep -Fnvx -f "$canonical_output" "$discovery" |
      /usr/bin/awk 'NR <= 5 { printf "Unexpected discovery line: %.200s\n", $0 }' >&2 || true
    exit 3
  fi
  python3 -B "$script_dir/ci-shards.py" select --list "$canonical_output" \
    --graph "$ci_shard_graph" --index "$ci_shard_index" --out "$selected"
  if [[ ! -s "$selected" ]]; then
    printf '%s\n' 'error: CI shard selected zero test identifiers' >&2
    exit 3
  fi
  if [[ "$ci_shard_index" = 0 ]]; then
    printf '%s\n' 'Running the native Backlinks regression in a fresh AppKit host.'
    run_test_selection "$backlinks_selector" backlinks
  fi
  printf '%s\n' 'Running focused native preflight before the CI shard.'
  run_test_selection "$preflight_regex" preflight

  : > "$matches"
  while IFS= read -r identifier || [[ -n "$identifier" ]]; do
    identifier_size=$((2 * ${#identifier} + 2))
    if (( identifier_size + 3 > max_filter_bytes )); then
      printf '%s\n' 'error: CI shard identifier exceeds the AppKit filter limit' >&2
      exit 3
    fi
    if (( batch_count == max_batch_tests || filter_size + identifier_size > max_filter_bytes )); then
      run_matched_tests '' "shard-$batch" "$batch_count" < /dev/null
      batch=$((batch + 1))
      batch_count=0
      filter_size=3
      : > "$matches"
    fi
    printf '%s\n' "$identifier" >> "$matches"
    batch_count=$((batch_count + 1))
    filter_size=$((filter_size + identifier_size))
  done < "$selected"
  if (( batch_count == 0 )); then
    printf '%s\n' 'error: CI shard did not produce a non-empty final batch' >&2
    exit 3
  fi
  run_matched_tests '' "shard-$batch" "$batch_count"
  python3 -B "$script_dir/ci-shards.py" record --list "$canonical_output" \
    --selected "$state_dir/shard-completed" --graph "$ci_shard_graph" --index "$ci_shard_index" \
    --out "$ci_shard_receipt"
}

if (( ci_shard )); then
  run_ci_shard
  exit 0
fi

if [[ "$identifier_regex" = '^.+$' ]] && hosted_backlinks_ci; then
  printf '%s\n' 'Running the native Backlinks regression in a fresh AppKit host.'
  run_test_selection "$backlinks_selector" backlinks
fi
if [[ -n "$preflight_regex" ]]; then
  printf '%s\n' 'Running focused native preflight before the full test graph.'
  run_test_selection "$preflight_regex" preflight
fi
run_test_selection "$identifier_regex" run
