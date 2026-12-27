#!/usr/bin/env python3
import hashlib
import itertools
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(sys.argv[1]).resolve()
workflow_path = root / ".github/workflows/ci.yml"
current_workflow = workflow_path.read_text()

qualification_guard = "!inputs.namespace_qualification_only"
qualification_job = "namespace-qualification"
native_jobs = (
    "macos-build", "macos-validation", "macos-enhanced", "ordinary-test-diagnostic",
)
native_routing = "runs-on: macos-26"
for workflow in workflow_path.parent.iterdir():
    if workflow.suffix in {".yml", ".yaml"} and "blacksmith-" in workflow.read_text():
        raise SystemExit(f"Blacksmith runner labels are not allowed in {workflow.name}")
full_ci_job_names = {
    "detect-changes": "Detect documentation-only changes",
    "macos-build": "macOS ordinary graph and package",
    "macos-validation": "macOS ordinary repeat and bundle validation",
    "docs-validation": "Validate README-only change",
    "macos": "macOS build and tests",
    "macos-enhanced": "macOS Enhanced Local candidate gates",
}
diagnostic_name_predicate = (
    "github.event_name == 'workflow_dispatch' && "
    "(inputs.namespace_qualification_only || "
    "inputs.ordinary_test_diagnostic_selector != '')"
)


def diagnostic_only_name(original):
    return (
        "${{ (" + diagnostic_name_predicate + ") && "
        "'Diagnostic-only / " + original + "' || '" + original + "' }}"
    )
full_graph_condition = (
    "if: ${{ "
    f"{qualification_guard} && needs.detect-changes.result == 'success' && "
    "needs.detect-changes.outputs.route == 'full' }}"
)
aggregate_condition = (
    "if: ${{ "
    f"{qualification_guard} && always() && (github.event_name != 'workflow_dispatch' "
    "|| inputs.ordinary_test_diagnostic_selector == '') }}"
)
qualified_concurrency = (
    "  group: ci-${{ github.event_name == 'workflow_dispatch' && "
    "inputs.namespace_qualification_only && 'runner-qualification-' || "
    "github.event_name == 'workflow_dispatch' && "
    "inputs.ordinary_test_diagnostic_selector != '' && 'focused-' || '' }}"
    "${{ github.event.pull_request.number || github.ref }}"
)
prior_concurrency = (
    "  group: ci-${{ github.event_name == 'workflow_dispatch' && "
    "inputs.ordinary_test_diagnostic_selector != '' && 'focused-' || '' }}"
    "${{ github.event.pull_request.number || github.ref }}"
)

def job_block(contents, job_id):
    match = re.search(rf"^  {re.escape(job_id)}:\n", contents, re.M)
    if match is None:
        raise SystemExit(f"missing CI job: {job_id}")
    following = re.search(r"^  [A-Za-z0-9_-]+:\n", contents[match.end():], re.M)
    end = match.end() + following.start() if following else len(contents)
    return match.start(), end, contents[match.start():end]

dispatch = re.search(
    r"^  workflow_dispatch:\n(?P<body>.*?)(?=^permissions:\n)",
    current_workflow,
    re.M | re.S,
)
if dispatch is None:
    raise SystemExit("workflow_dispatch inputs are missing")
input_blocks = {}
for input_name in ("folder_navigator_probe", "folder_navigator_recording"):
    if dispatch.group("body").count(f"{input_name}:") != 1:
        raise SystemExit(f"workflow_dispatch must declare one {input_name} input")
    input_match = re.search(
        rf"^      {re.escape(input_name)}:\n(?:^ {{8}}.*\n)+",
        current_workflow,
        re.M,
    )
    if input_match is None:
        raise SystemExit(f"{input_name} input block is missing")
    input_block = input_match.group(0)
    for required in ("required: false", "type: boolean", "default: false"):
        if required not in input_block:
            raise SystemExit(f"{input_name} input omitted: {required}")
    input_blocks[input_name] = input_block

supplemental_jobs = (
    (
        "folder-navigator-diagnostic",
        "Supplemental folder navigator diagnostic (ordinary)",
        "Scripts/run-nonempty-swift-tests.sh '^.*FolderNavigatorPresentationTests.*$'",
        False,
    ),
    (
        "folder-navigator-diagnostic-enhanced",
        "Supplemental folder navigator diagnostic (Enhanced)",
        "Scripts/run-nonempty-enhanced-tests.sh '^.*FolderNavigatorPresentationTests.*$'",
        True,
    ),
)
recording_environment = (
    "FLECK_FOLDER_NAVIGATOR_DIAGNOSTIC: "
    "${{ inputs.folder_navigator_recording && '1' || '0' }}"
)
for job_id, job_name, selector, enhanced in supplemental_jobs:
    _, _, block = job_block(current_workflow, job_id)
    for required in (
        f"name: {job_name}",
        "if: ${{ github.event_name == 'workflow_dispatch' && "
        f"inputs.folder_navigator_probe && {qualification_guard} }}",
        "runs-on: macos-26",
        recording_environment,
        'test "$source_commit" = "$GITHUB_SHA"',
        selector,
    ):
        if required not in block:
            raise SystemExit(f"supplemental CI job {job_id} omitted: {required}")
    if block.count(recording_environment) != 1:
        raise SystemExit(f"supplemental CI job {job_id} has unexpected diagnostic recording")
    if enhanced != ("Scripts/test-enhanced-candidate-pin.sh" in block):
        raise SystemExit(f"supplemental CI job {job_id} has unexpected candidate pin validation")
    if "namespace-profile" in block:
        raise SystemExit(f"supplemental CI job {job_id} must stay GitHub-hosted")

def step_block(contents, name):
    match = re.search(rf"^      - name: {re.escape(name)}\n", contents, re.M)
    if match is None:
        raise SystemExit(f"missing CI step: {name}")
    following = re.search(r"^      - name: ", contents[match.end():], re.M)
    end = match.end() + following.start() if following else len(contents)
    return match.start(), end, contents[match.start():end]

ordinary_name = "Test ordinary graph"
candidate_name = "Test Enhanced Local candidate graph"
ordinary = step_block(current_workflow, ordinary_name)[2]
candidate = step_block(current_workflow, candidate_name)[2]
for name, block, selector in (
    (ordinary_name, ordinary, "Scripts/run-nonempty-swift-tests.sh '^.+$'"),
    (candidate_name, candidate, "Scripts/run-nonempty-enhanced-tests.sh '^.+$'"),
):
    if 'FLECK_NATIVE_CAPTURE_QA: "0"' not in block or selector not in block:
        raise SystemExit(f"CI {name} did not explicitly disable only native capture QA")

build = job_block(current_workflow, "macos-build")[2]
validation = job_block(current_workflow, "macos-validation")[2]
enhanced = job_block(current_workflow, "macos-enhanced")[2]
aggregate = job_block(current_workflow, "macos")[2]
detector = job_block(current_workflow, "detect-changes")[2]
for job_id, block, required_values in (
    (
        "macos-build", build,
        (
            diagnostic_only_name("macOS ordinary graph and package"),
            "needs: detect-changes",
            full_graph_condition, native_routing, "timeout-minutes: 90",
            "python3 -B -m unittest discover -s Tests/Scripts -p test_ci_docs_path.py",
        ),
    ),
    (
        "macos-validation", validation,
        (
            "needs: detect-changes", full_graph_condition, native_routing,
            "timeout-minutes: 90",
            'FLECK_NATIVE_CAPTURE_QA: "0"', "unset FLECK_ENHANCED_CANDIDATE FLECK_APP",
            "bash Tests/Scripts/validate-macos-no-launch.test.sh", "Scripts/validate-macos.sh",
            "Strict native screenshot/pixel capture: NOT RUN",
        ),
    ),
    (
        "macos", aggregate,
        (
            diagnostic_only_name("macOS build and tests"),
            aggregate_condition,
            "needs: [detect-changes, docs-validation, macos-build, macos-validation, macos-enhanced]",
            "runs-on: ubuntu-24.04",
        ),
    ),
):
    for required in required_values:
        if required not in block:
            raise SystemExit(f"CI split job {job_id} omitted: {required}")
for block in (build, validation):
    for required in (
        "fetch-depth: 0", "ref: ${{ github.sha }}", "FLECK_BUILD_IDENTITY_MODE: ci-unverified",
        'test "$(git rev-parse HEAD)" = "$GITHUB_SHA"',
        'test -z "$(git status --porcelain)"',
        "source_commit: ${{ steps.source.outputs.commit }}",
        "source_tree: ${{ steps.source.outputs.tree }}",
        "product_version: ${{ steps.source.outputs.version }}",
    ):
        if required not in block:
            raise SystemExit(f"CI split source identity omitted: {required}")

tooling = step_block(build, "Test performance measurement tooling")[2]
for required in (
    "unset FLECK_ENHANCED_CANDIDATE FLECK_PERF_RUN FLECK_PERF_PREBUILT_RECEIPT",
    "python3 -B -m unittest discover -s Tests/Scripts -p test_validate_perf_prebuilt.py",
    "python3 -B -m unittest discover -s Tests/Scripts -p test_appkit_preflight.py",
    "Tests/Scripts/prebuilt-perf-wrapper.test.sh",
    "Scripts/test-nonempty-swift-test-runners.sh",
):
    if required not in tooling:
        raise SystemExit(f"CI performance tooling step omitted: {required}")

homebrew_environment = '      HOMEBREW_NO_AUTO_UPDATE: "1"\n'
for job_id, block in (
    ("macos-build", build),
    ("macos-validation", validation),
    ("macos-enhanced", enhanced),
):
    if block.split("    steps:\n", 1)[0].count(homebrew_environment) != 1:
        raise SystemExit(f"CI {job_id} must set HOMEBREW_NO_AUTO_UPDATE once")

detector_step = (
    "      - name: Check full-route CI contract and portable script tests\n"
    "        if: ${{ steps.detect.outputs.route == 'full' }}\n"
    "        run: |\n"
    "          python3 -B Scripts/check-ci-contract.py .\n"
    "          python3 -B -m unittest discover -s Tests/Scripts -p test_ci_namespace_qualification.py\n"
    "          python3 -B -m unittest discover -s Tests/Scripts -p test_appkit_preflight.py\n"
    "          python3 -B -m unittest discover -s Tests/Scripts -p test_ci_contract.py\n"
)
if current_workflow.count(detector_step) != 1:
    raise SystemExit("CI full-route detector contract step must occur exactly once")
if detector_step not in detector:
    raise SystemExit("CI full-route detector contract step must run in detect-changes")
classify_step = step_block(detector, "Classify exact pull request changes")[2]
if detector.index(detector_step) < detector.index(classify_step):
    raise SystemExit("CI full-route detector contract step must follow classification")
if not detector.rstrip("\n").endswith(detector_step.rstrip("\n")):
    raise SystemExit("CI full-route detector contract step must be the final detector step")

if current_workflow.count(diagnostic_only_name("macOS build and tests")) != 1:
    raise SystemExit("CI required aggregate diagnostic name must occur exactly once")
for block in (build, validation, aggregate):
    if re.search(r"uses: .*actions/(?:cache|upload-artifact|download-artifact)", block):
        raise SystemExit("CI ordinary/validation split must not transfer caches or artifacts")

jobs_section = re.search(r"^jobs:\n", current_workflow, re.M)
if jobs_section is None:
    raise SystemExit("CI jobs section is missing")
job_ids = re.findall(
    r"^  ([a-z0-9-]+):\n", current_workflow[jobs_section.end():], re.M
)
existing_jobs = tuple(job_id for job_id in job_ids if job_id != qualification_job)
for job_id in job_ids:
    _, _, block = job_block(current_workflow, job_id)
    condition = re.search(r"^    if: (.+)$", block, re.M)
    if condition is None:
        raise SystemExit(f"CI job {job_id} has no dispatch condition")
    runners = re.findall(r"^    runs-on: (.+)$", block, re.M)
    if len(runners) != 1:
        raise SystemExit(f"CI job {job_id} must have exactly one runner selection")
    if job_id in ("detect-changes", "docs-validation", "macos"):
        expected_runner = "ubuntu-24.04"
    else:
        expected_runner = "macos-26"
    if runners[0] != expected_runner:
        raise SystemExit(f"CI job {job_id} must use {expected_runner}")
    if job_id == qualification_job:
        if condition.group(1) != (
            "${{ github.event_name == 'workflow_dispatch' && "
            "inputs.namespace_qualification_only }}"
        ):
            raise SystemExit("CI qualification job must be the only qualification-only route")
    elif condition.group(1).count(qualification_guard) != 1:
        raise SystemExit(f"CI job {job_id} must skip namespace qualification-only runs")

qualification = job_block(current_workflow, qualification_job)[2]
for required in (
    "name: GitHub-hosted macOS runner metadata qualification",
    "runs-on: macos-26",
    "timeout-minutes: 5",
    '      HOMEBREW_NO_AUTO_UPDATE: "1"\n',
):
    if required not in qualification:
        raise SystemExit(f"CI qualification job omitted: {required}")
qualification_tail = (
    "          if command -v rg >/dev/null 2>&1; then\n"
    "            printf 'rg: present (%s)\\n' \"$(rg --version | head -n 1)\"\n"
    "          else\n"
    "            printf 'rg: absent\\n'\n"
    "          fi\n"
)
if not current_workflow.endswith(qualification_tail):
    raise SystemExit("CI qualification job must remain the final workflow content")

gate = step_block(aggregate, "Require docs-only or full current-source coverage")[2]
run_body = re.search(r"^        run: \|\n(.*)", gate, re.M | re.S)
if run_body is None:
    raise SystemExit("CI aggregate shell body is missing")
gate_script = "\n".join(line[10:] for line in run_body.group(1).splitlines() if line)
gate_environment = {
    "PATH": "/usr/bin:/bin", "GITHUB_SHA": "fixture-commit",
    "DETECTOR_RESULT": "success", "ROUTE": "full",
    "DETECTED_COMMIT": "fixture-commit", "DETECTED_TREE": "fixture-tree",
    "DETECTED_VERSION": "1.0.0-beta.1", "DETECTED_WORKFLOW_SHA256": "a" * 64,
    "DOCS_RESULT": "skipped", "DOCS_COMMIT": "", "DOCS_TREE": "",
    "DOCS_VERSION": "", "DOCS_WORKFLOW_SHA256": "",
    "INITIAL_COMMIT": "fixture-commit", "VALIDATION_COMMIT": "fixture-commit",
    "INITIAL_TREE": "fixture-tree", "VALIDATION_TREE": "fixture-tree",
    "INITIAL_VERSION": "1.0.0-beta.1", "VALIDATION_VERSION": "1.0.0-beta.1",
}
for results in itertools.product(("success", "failure", "cancelled", "skipped"), repeat=3):
    environment = dict(
        gate_environment, INITIAL_RESULT=results[0], VALIDATION_RESULT=results[1],
        ENHANCED_RESULT=results[2],
    )
    result = subprocess.run(("/bin/bash", "-c", gate_script), env=environment, capture_output=True)
    if (result.returncode == 0) != (results == ("success", "success", "success")):
        raise SystemExit(f"CI aggregate did not fail closed for {results}")
for key, value in (
    ("VALIDATION_COMMIT", "wrong"), ("VALIDATION_TREE", "wrong"),
    ("VALIDATION_VERSION", "wrong"), ("INITIAL_COMMIT", ""),
    ("INITIAL_TREE", ""), ("INITIAL_VERSION", ""),
):
    environment = dict(
        gate_environment, INITIAL_RESULT="success", VALIDATION_RESULT="success",
        ENHANCED_RESULT="success",
    )
    environment[key] = value
    if subprocess.run(("/bin/bash", "-c", gate_script), env=environment, capture_output=True).returncode == 0:
        raise SystemExit(f"CI aggregate accepted source identity drift in {key}")

boundary_names = (
    "Declare native capture boundary (ordinary graph)",
    "Declare native capture boundary (candidate graph)",
)
normalized_workflow = current_workflow.replace(detector_step, "", 1)
for job_id in ("macos-build", "macos-validation", "macos-enhanced"):
    start, end, block = job_block(normalized_workflow, job_id)
    block = block.replace(homebrew_environment, "", 1)
    if job_id != "macos-enhanced":
        watchdog = '      FLECK_TEST_APPKIT_WATCHDOG_SECONDS: "1800"\n'
        if block.count(watchdog) != 1:
            raise SystemExit(f"CI {job_id} AppKit watchdog changed")
        block = block.replace(watchdog, watchdog.replace("1800", "4800"), 1)
    normalized_workflow = normalized_workflow[:start] + block + normalized_workflow[end:]
failure_directory = '          FLECK_DICTIONARY_SETTINGS_FAILURE_DIR: ${{ runner.temp }}/fleck-vocabulary-failures\n'
failure_upload = (
    '      - name: Upload synthetic Vocabulary test failures\n'
    '        if: failure()\n'
    '        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a\n'
    '        with:\n'
    '          name: vocabulary-enhanced-test-failures\n'
    '          path: ${{ runner.temp }}/fleck-vocabulary-failures/\n'
    '          if-no-files-found: ignore\n'
    '          retention-days: 7\n'
)
if failure_directory not in candidate.split("        run:", 1)[0] or candidate + failure_upload not in enhanced:
    raise SystemExit("CI Enhanced failure evidence changed")
normalized_workflow = normalized_workflow.replace(failure_directory, "", 1).replace(failure_upload, "", 1)

edition_tests = (root / "Tests/Scripts/test_release_editions.py", root / "Scripts/test-release-edition-gates.sh")
if any(path.is_file() for path in edition_tests):
    edition_step = (
        "      - name: Test release edition gates\n"
        "        run: |\n"
        "          python3 -B -m unittest discover -s Tests/Scripts -p test_release_editions.py\n"
        "          Scripts/test-release-edition-gates.sh\n"
    )
    if not all(path.is_file() for path in edition_tests) or (
        edition_step + "      - name: Verify ordinary source remained pinned\n" not in build
    ):
        raise SystemExit("CI release edition gates are incomplete")
    normalized_workflow = normalized_workflow.replace(edition_step, "", 1)

# Assert the exact additive merge-queue contract before restoring the immutable baseline.
queue_workflow_additions = (
    (
        '    branches: [main]\n'
        '  merge_group:\n'
        '    types: [checks_requested]\n'
        '    branches: [main]\n'
        '  workflow_dispatch:\n',
        '    branches: [main]\n'
        '  workflow_dispatch:\n',
    ),
    (
        '      ENHANCED_RESULT: ${{ needs.macos-enhanced.result }}\n'
        '      ENHANCED_COMMIT: ${{ needs.macos-enhanced.outputs.source_commit }}\n'
        '      ENHANCED_TREE: ${{ needs.macos-enhanced.outputs.source_tree }}\n'
        '      ENHANCED_VERSION: ${{ needs.macos-enhanced.outputs.product_version }}\n'
        '      INITIAL_COMMIT: ${{ needs.macos-build.outputs.source_commit }}\n',
        '      ENHANCED_RESULT: ${{ needs.macos-enhanced.result }}\n'
        '      INITIAL_COMMIT: ${{ needs.macos-build.outputs.source_commit }}\n',
    ),
    (
        '          test "${#DETECTED_WORKFLOW_SHA256}" -eq 64\n'
        '          if [[ "${GITHUB_EVENT_NAME:-}" == merge_group ]]; then\n'
        '            test "$ROUTE" = full\n'
        '            test "$ENHANCED_COMMIT" = "$DETECTED_COMMIT"\n'
        '            test "$ENHANCED_TREE" = "$DETECTED_TREE"\n'
        '            test "$ENHANCED_VERSION" = "$DETECTED_VERSION"\n'
        '          fi\n'
        '          case "$ROUTE" in\n',
        '          test "${#DETECTED_WORKFLOW_SHA256}" -eq 64\n'
        '          case "$ROUTE" in\n',
    ),
    (
        '    timeout-minutes: 90\n'
        '    outputs:\n'
        '      source_commit: ${{ steps.queue-source.outputs.source_commit }}\n'
        '      source_tree: ${{ steps.queue-source.outputs.source_tree }}\n'
        '      product_version: ${{ steps.queue-source.outputs.product_version }}\n'
        '    env:\n',
        '    timeout-minutes: 90\n'
        '    env:\n',
    ),
    (
        '        uses: actions/checkout@de0fac2e4500dabe0009e67214ff5f5447ce83dd\n'
        '      - name: Verify queued Enhanced checkout\n'
        "        if: ${{ github.event_name == 'merge_group' }}\n"
        '        run: |\n'
        '          test "$(git rev-parse HEAD)" = "$GITHUB_SHA"\n'
        '          test -z "$(git status --porcelain)"\n'
        '      - name: Toolchain\n',
        '        uses: actions/checkout@de0fac2e4500dabe0009e67214ff5f5447ce83dd\n'
        '      - name: Toolchain\n',
    ),
    (
        '\n'
        '      - name: Verify Enhanced coverage source remained pinned\n'
        '        id: queue-source\n'
        "        if: ${{ github.event_name == 'merge_group' }}\n"
        '        run: |\n'
        '          set -euo pipefail\n'
        '          test "$(git rev-parse HEAD)" = "$GITHUB_SHA"\n'
        '          test -z "$(git status --porcelain)"\n'
        '          {\n'
        '            printf \'source_commit=%s\\n\' "$(git rev-parse HEAD)"\n'
        '            printf \'source_tree=%s\\n\' "$(git rev-parse HEAD^{tree})"\n'
        '            printf \'product_version=%s\\n\' "$(cat VERSION)"\n'
        '          } >> "$GITHUB_OUTPUT"\n'
        '\n'
        '  own-window-capture-probe:\n',
        '\n'
        '  own-window-capture-probe:\n',
    ),
)
for queued_block, baseline_block in queue_workflow_additions:
    if normalized_workflow.count(queued_block) != 1:
        raise SystemExit("CI merge-queue addition is missing, moved, or duplicated")
    normalized_workflow = normalized_workflow.replace(queued_block, baseline_block, 1)

preflight_environment = re.search(
    r"^env:\n  FLECK_EDITOR_PREFLIGHT_SELECTOR: '([^']+)'\n\n",
    current_workflow, re.M,
)
if preflight_environment is None:
    raise SystemExit("shared native editor preflight selector is missing")
preflight_selector = preflight_environment.group(1)
expected_preflight_tests = (
    "doubleClickSelectsTheWordUnderThePointer(usePlainTextView:)",
    "tripleClickSelectsTheParagraphUnderThePointer(usePlainTextView:)",
    "shiftClickExtendsTheSelectionNatively(usePlainTextView:)",
    "doubleClickOnAChecklistMarkerStillTogglesIt()",
    "clickInsideLinkLabelSelectsTheWholeLink()",
    "deletingAWholeSelectedLinkLeavesNoStrayBrackets()",
    "movingTheCaretNeverChangesAMarker()",
)
if not (preflight_selector.startswith("^") and preflight_selector.endswith("$")
        and len(preflight_selector) <= 160):
    raise SystemExit("native editor preflight selector must stay bounded and anchored")
for identifier in expected_preflight_tests:
    if re.fullmatch(preflight_selector, "FleckAppTests." + identifier) is None:
        raise SystemExit(f"native preflight omitted {identifier}")
if re.fullmatch(preflight_selector, "FleckCoreTests.unrelated()") is not None:
    raise SystemExit("native editor preflight selected unrelated tests")
normalized_workflow = normalized_workflow.replace(preflight_environment.group(0), "", 1)
preflight_assignment = (
    "          FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR: "
    "${{ env.FLECK_EDITOR_PREFLIGHT_SELECTOR }}\n"
)
if current_workflow.count(preflight_assignment) != 3:
    raise SystemExit("native preflight must be scoped to the three full graph steps")
for name in (
    ordinary_name, candidate_name,
    "Validate non-launching bundle metadata, signature, and packaging",
):
    start, end, block = step_block(normalized_workflow, name)
    if block.count(preflight_assignment) != 1:
        raise SystemExit(f"CI {name} omitted its native preflight")
    removal = preflight_assignment
    if name.startswith("Validate non-launching"):
        removal = "        env:\n" + removal
    normalized_workflow = (
        normalized_workflow[:start] + block.replace(removal, "", 1)
        + normalized_workflow[end:]
    )
preflight_control = (
    "          python3 -B -m unittest discover -s Tests/Scripts -p test_appkit_preflight.py\n"
)
if normalized_workflow.count(preflight_control) != 1:
    raise SystemExit("native preflight runner controls must run once in CI")
normalized_workflow = normalized_workflow.replace(preflight_control, "", 1)
normalized_inputs = dict(input_blocks)
for input_name in ("namespace_qualification_only",):
    if dispatch.group("body").count(f"{input_name}:") != 1:
        raise SystemExit(f"workflow_dispatch must declare one {input_name} input")
    input_match = re.search(
        rf"^      {re.escape(input_name)}:\n(?:^ {{8}}.*\n)+",
        current_workflow,
        re.M,
    )
    if input_match is None:
        raise SystemExit(f"{input_name} input block is missing")
    if input_name == "namespace_qualification_only":
        for required in ("required: false", "type: boolean", "default: false"):
            if required not in input_match.group(0):
                raise SystemExit(f"{input_name} input omitted: {required}")
    normalized_inputs[input_name] = input_match.group(0)
for input_name, input_block in normalized_inputs.items():
    if normalized_workflow.count(input_block) != 1:
        raise SystemExit(f"{input_name} input block must occur exactly once")
    normalized_workflow = normalized_workflow.replace(input_block, "", 1)
if normalized_workflow.count(qualified_concurrency) != 1:
    raise SystemExit("namespace qualification concurrency isolation changed")
normalized_workflow = normalized_workflow.replace(qualified_concurrency, prior_concurrency, 1)
start, end, _ = job_block(normalized_workflow, qualification_job)
if start >= 2 and normalized_workflow[start - 2:start] == "\n\n":
    start -= 1
normalized_workflow = normalized_workflow[:start] + normalized_workflow[end:]
normalized_workflow, guarded_prefixes = re.subn(
    r"^(    if: \$\{\{ )" + re.escape(qualification_guard) + r" && ",
    r"\1",
    normalized_workflow,
    flags=re.M,
)
normalized_workflow, guarded_suffixes = re.subn(
    r" && " + re.escape(qualification_guard) + r" \}\}$",
    " }}",
    normalized_workflow,
    flags=re.M,
)
if guarded_prefixes + guarded_suffixes != len(existing_jobs):
    raise SystemExit("declared qualification guard normalization lost a job condition")
for job_id, _, _, _ in supplemental_jobs:
    start, end, _ = job_block(normalized_workflow, job_id)
    if start >= 2 and normalized_workflow[start - 2:start] == "\n\n":
        start -= 1
    normalized_workflow = normalized_workflow[:start] + normalized_workflow[end:]
for name in boundary_names:
    start, end, block = step_block(normalized_workflow, name)
    for required in (
        "Strict native screenshot/pixel capture: NOT RUN",
        "separate native-QA artifact and status-receipt evidence",
        "does not claim full native screenshot coverage",
        "All other full-graph selectors and assertions remain enabled",
        '>> "$GITHUB_STEP_SUMMARY"',
    ):
        if required not in block:
            raise SystemExit(f"CI disclosure step {name} omitted: {required}")
    normalized_workflow = normalized_workflow[:start] + normalized_workflow[end:]

for name in (ordinary_name, candidate_name):
    start, end, block = step_block(normalized_workflow, name)
    environment = '        env:\n          FLECK_NATIVE_CAPTURE_QA: "0"\n'
    if block.count(environment) != 1:
        raise SystemExit(f"CI {name} has unexpected native-capture environment changes")
    normalized_workflow = (
        normalized_workflow[:start]
        + block.replace(environment, "", 1)
        + normalized_workflow[end:]
    )
# Reverse only the approved portable runner changes before comparing the
# original frozen coverage contract; the actual labels are asserted above.
for job_id in ("detect-changes", "docs-validation", "macos"):
    start, end, block = job_block(normalized_workflow, job_id)
    normalized_workflow = (normalized_workflow[:start]
        + block.replace("runs-on: ubuntu-24.04", "runs-on: namespace-profile-fleck", 1)
        + normalized_workflow[end:])
if enhanced.count("NOT RUN in hosted CI (FLECK_NATIVE_CAPTURE_QA=0).") != 1:
    raise SystemExit("Enhanced CI must declare its native-capture boundary")
for job_id, original in full_ci_job_names.items():
    dynamic_name = diagnostic_only_name(original)
    if normalized_workflow.count(dynamic_name) != 1:
        raise SystemExit(f"CI diagnostic-only name fixture changed for {job_id}")
    normalized_workflow = normalized_workflow.replace(dynamic_name, original, 1)
start, end, diagnostic = job_block(normalized_workflow, "ordinary-test-diagnostic")
pointer_arm = re.findall(
    r'^          if \[\[ "\$FLECK_TEST_SELECTOR" == '
    r"'\^FleckPointerControlUITests\[\.\]testNativeButtonAcceptsCoordinateClick\[\(\]\[\)\]\$' "
    r"\]\]; then\n(?:^ {12}[^\n]*\n)+^          fi\n",
    diagnostic, re.M,
)
if len(pointer_arm) != 1 or hashlib.sha256(pointer_arm[0].encode()).hexdigest() != (
    "d3ff255d1741d8170108170208378bc4fbfdbbe279b539b8abd5558e908c088b"
):
    raise SystemExit("supplemental XCTest pointer control fixture changed")
normalized_workflow = (
    normalized_workflow[:start] + diagnostic.replace(pointer_arm[0], "", 1) + normalized_workflow[end:]
)
stable_updater_input = (
    "      stable_updater_fixture:\n"
    "        description: Exercise the synthetic Sparkle install and relaunch in the ordinary macOS lane.\n"
    "        required: false\n"
    "        type: boolean\n"
    "        default: false\n"
)
if normalized_workflow.count(stable_updater_input) != 1:
    raise SystemExit("stable updater fixture input changed")
normalized_workflow = normalized_workflow.replace(stable_updater_input, "", 1)
start, end, build_job = job_block(normalized_workflow, "macos-build")
build_checkout = "          ref: ${{ github.sha }}\n"
if build_job.count(build_checkout + "          persist-credentials: false\n") != 1:
    raise SystemExit("CI macos-build checkout must not persist credentials")
build_job = build_job.replace(build_checkout + "          persist-credentials: false\n", build_checkout, 1)
updater_step = re.findall(
    r"^      - name: Verify synthetic updater install and relaunch\n(?:^ {8}[^\n]*\n)+",
    build_job, re.M,
)
if len(updater_step) != 1 or hashlib.sha256(updater_step[0].encode()).hexdigest() != (
    "026b4dcac615c3c0ab2e4f009de768e46e241ae1336dd55951ee999b82cd4c33"
):
    raise SystemExit("stable updater fixture step changed")
build_job = build_job.replace(updater_step[0], "", 1)
normalized_workflow = normalized_workflow[:start] + build_job + normalized_workflow[end:]
if hashlib.sha256(normalized_workflow.encode()).hexdigest() != (
    "233bed77d0ba5836d08b9d0b1eb24e8e2ad6cbae258040d06bf24045fc9028a1"
):
    raise SystemExit(
        "CI changed outside the declared qualification, native routing, split, "
        "and native-capture boundary fixture"
    )

test_name = "hostedGlassAndSolidMenuPanelsCaptureSyntheticChromeAndOpaqueEditor"
test_path = root / "Tests/FleckAppTests/AppKitEditorTests.swift"
current_tests = test_path.read_text()

def test_function(contents, name):
    match = re.search(
        rf"^(?:private )?func {re.escape(name)}\(\) async throws \{{\n(.*?)^\}}",
        contents,
        re.M | re.S,
    )
    if match is None:
        raise SystemExit(f"missing native capture test function: {name}")
    return match.group(1)

if test_function(current_tests, test_name) != (
    "  try #require(CGPreflightScreenCaptureAccess())\n"
    "  try await captureHostedGlassAndSolidMenuPanels()\n"
):
    raise SystemExit("strict native capture test body changed")
if current_tests.count('ProcessInfo.processInfo.environment["FLECK_NATIVE_CAPTURE_QA"]') != 1:
    raise SystemExit("strict native capture test has unexpected opt-in traits")
strict_declaration = current_tests[current_tests.rfind("@Test", 0, current_tests.index(f"func {test_name}")):current_tests.index(f"func {test_name}")]
expected_declaration = (
    "@Test(\n"
    "  .enabled(\n"
    '    if: ProcessInfo.processInfo.environment["FLECK_NATIVE_CAPTURE_QA"] == "1"\n'
    "  )\n"
    ")\n"
    "@MainActor\n"
)
if strict_declaration != expected_declaration:
    raise SystemExit("strict native capture test is not gated only by the explicit 1 opt-in")

capture_helper_body = test_function(current_tests, "captureHostedGlassAndSolidMenuPanels")
if hashlib.sha256(capture_helper_body.encode()).hexdigest() != (
    "b79f2e51b9996eb4ed0e7fd6b3675d454081a1eb86905aa0fc2a8f650476b434"
):
    raise SystemExit("strict native capture helper body changed from its approved fixture")

probe_name = "hostedOwnWindowCaptureCapabilityProbe"
probe_function_start = current_tests.index(f"func {probe_name}")
probe_annotation_start = current_tests.rfind("@Test", 0, probe_function_start)
probe_declaration = current_tests[probe_annotation_start:probe_function_start]
expected_probe_declaration = (
    "@Test(\n"
    "  .enabled(\n"
    '    if: ProcessInfo.processInfo.environment["FLECK_GLASS_SYNTHETIC_CAPTURE_DIR"] != nil\n'
    "  )\n"
    ")\n"
    "@MainActor\n"
)
expected_probe_body = (
    "  let preflightObservation = CGPreflightScreenCaptureAccess()\n"
    '  print("CGPreflightScreenCaptureAccess() observation only: \\(preflightObservation)")\n'
    "  try await captureHostedGlassAndSolidMenuPanels()\n"
)
if (
    probe_declaration != expected_probe_declaration
    or test_function(current_tests, probe_name) != expected_probe_body
):
    raise SystemExit("supplemental own-window capture probe changed")
