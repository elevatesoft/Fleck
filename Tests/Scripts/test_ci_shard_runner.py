import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
RUNNER = (ROOT / "Scripts/run-swift-tests-with-appkit-host.sh").read_text()
VALIDATION = RUNNER[
    RUNNER.index("readonly backlinks_selector="):RUNNER.index("prebuilt_mode=0")
]
HOSTED_VALIDATION = RUNNER[
    RUNNER.index("hosted_backlinks_ci()"):RUNNER.index("readonly vocabulary_diagnostic_selector=")
]
EXECUTION = RUNNER[RUNNER.index("readonly list_output="):]
DISCOVERY_PROLOGUE = (
    "MODELS_CLICK_PROBE_INSTALL class=AppKitTestProbeApplication "
    "exactPrincipalClass=true beforeTestBundle=true\n"
)
BACKLINKS = "FleckAppTests.NotesPanelBacklinksTests/NotesPanelBacklinksPopoverReclaimsEditorSpace()"
PREFLIGHT = "FleckAppTests.editorPreflight()"
FOCUSED = r"^FleckAppTests\.editorPreflight\(\)$"
CANONICAL = (BACKLINKS, PREFLIGHT) + tuple(
    f"FleckCoreTests.SampleSuite/test{number:03d}({'fixtureArgument' * 8}:)"
    for number in range(175)
)

MOCK_HOST = r'''
launch_host() {
  local phase="$1"
  shift
  printf 'host\t%s\t%s\n' "$phase" "$*" >> "$state_dir/trace"
  if [[ "$phase" = list ]]; then
    if [[ ${FIXTURE_DISCOVERY+x} ]]; then
      printf '%s' "$FIXTURE_DISCOVERY"
    else
      printf '%s\n' "$FIXTURE_IDENTIFIERS"
    fi
    return 0
  fi
  if [[ "$phase" = "${FIXTURE_FAIL_PHASE:-}" ]]; then
    return 37
  fi
  [[ $# = 3 && "$1" = --filter && "$3" = --no-parallel ]] || return 38
  python3 -B - "$2" "$phase" <<'PY'
import os
import re
import sys

selector, phase = sys.argv[1:]
count = sum(bool(re.search(selector, name + "/fixture"))
            for name in os.environ["FIXTURE_IDENTIFIERS"].splitlines())
if phase == os.environ.get("FIXTURE_WRONG_COUNT_PHASE"):
    count += 1
if phase == os.environ.get("FIXTURE_EMPTY_PHASE"):
    count = 0
print(f"✔ Test run with {count} tests in 1 suite passed after 0.001 seconds.")
PY
}
'''

MOCK_PLAN = '''
import json
from pathlib import Path
import os
import sys

command, *args = sys.argv[1:]
flags = dict(zip(args[::2], args[1::2]))
with Path(os.environ["state_dir"], "trace").open("a") as trace:
    print("plan", command, flags["--graph"], flags["--index"], sep="\\t", file=trace)
listed = Path(flags["--list"]).read_text().splitlines()
if command == "select":
    mode = os.environ.get("FIXTURE_PLAN_MODE")
    if mode == "error":
        sys.exit(39)
    selected = [] if mode == "empty" else [
        name for name in listed if "/NotesPanelBacklinksPopoverReclaimsEditorSpace(" not in name
    ]
    Path(flags["--out"]).write_text("\\n".join(selected))
else:
    assert command == "record"
    assert Path(flags["--selected"]).name == "shard-completed"
    selected = Path(flags["--selected"]).read_text().splitlines()
    assert set(selected) < set(listed)
    Path(flags["--out"]).write_text(json.dumps(selected))
'''


class CIShardRunnerTests(unittest.TestCase):
    def run_fixture(self, head_repo_id=None, real_plan=False, **overrides):
        with tempfile.TemporaryDirectory(prefix="fleck-shard-runner-") as directory:
            root = Path(directory)
            receipt = root / "receipt.json"
            if not real_plan:
                (root / "ci-shards.py").write_text(MOCK_PLAN)
            env = {
                "PATH": os.environ["PATH"],
                "state_dir": directory,
                "script_dir": str(ROOT / "Scripts") if real_plan else directory,
                "target_selected": "0",
                "identifier_regex": "^.+$",
                "open_path": "/usr/bin/open",
                "codesign_path": "/usr/bin/codesign",
                "GITHUB_ACTIONS": "true",
                "GITHUB_REPOSITORY_ID": "1310071245",
                "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_SHA": "b" * 40,
                "GITHUB_RUN_ID": "431",
                "GITHUB_RUN_ATTEMPT": "1",
                "FLECK_CI_PARALLEL_TRIAL": "1",
                "FLECK_NATIVE_CAPTURE_QA": "0",
                "FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR": FOCUSED,
                "FLECK_CI_SHARD_GRAPH": "ordinary",
                "FLECK_CI_SHARD_INDEX": "0",
                "FLECK_CI_SHARD_RECEIPT": str(receipt),
                "FIXTURE_IDENTIFIERS": "\n".join(CANONICAL),
            }
            if head_repo_id is not None:
                event = root / "event.json"
                event.write_text(json.dumps({"pull_request": {"head": {"repo": {"id": head_repo_id}}}}))
                env.update(GITHUB_EVENT_NAME="pull_request", GITHUB_EVENT_PATH=str(event))
            for key, value in overrides.items():
                if value is None:
                    env.pop(key, None)
                else:
                    env[key] = value
            result = subprocess.run(
                ["/bin/bash", "-c", "set -euo pipefail\n" + VALIDATION + HOSTED_VALIDATION
                 + MOCK_HOST + EXECUTION],
                env=env, text=True, capture_output=True, timeout=20,
            )
            trace = root / "trace"
            calls = [line.split("\t") for line in trace.read_text().splitlines()] if trace.exists() else []
            return result, calls, json.loads(receipt.read_text()) if receipt.exists() else None

    def test_serial_batches_cover_only_the_plan_and_record_last(self):
        result, calls, recorded = self.run_fixture()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls[:4], [
            ["host", "list", "--list-tests"], ["plan", "select", "ordinary", "0"],
            ["host", "backlinks",
             r"--filter ^(FleckAppTests\.NotesPanelBacklinksTests/NotesPanelBacklinksPopoverReclaimsEditorSpace\(\)/) --no-parallel"],
            ["host", "preflight", r"--filter ^(FleckAppTests\.editorPreflight\(\)/) --no-parallel"],
        ])
        self.assertEqual(calls[-1], ["plan", "record", "ordinary", "0"])
        batches = calls[4:-1]
        self.assertGreater(len(batches), 1)
        remainder = list(CANONICAL[1:])
        observed = []
        for number, (kind, phase, command) in enumerate(batches, start=1):
            self.assertEqual((kind, phase), ("host", f"shard-{number}"))
            selector = command.removeprefix("--filter ").removesuffix(" --no-parallel")
            self.assertLessEqual(len(selector.encode()), 8192)
            regex = re.compile(selector)
            members = [name for name in CANONICAL if regex.search(name + "/fixture")]
            self.assertTrue(members)
            self.assertNotIn(BACKLINKS, members)
            self.assertFalse(regex.search(members[0] + "unexpected/fixture"))
            observed.extend(members)
        self.assertEqual(observed, remainder)
        self.assertEqual(recorded, remainder)

    def test_real_plan_and_host_filters_cover_each_identifier_once(self):
        observed = []
        for index in range(5):
            result, calls, recorded = self.run_fixture(real_plan=True, FLECK_CI_SHARD_INDEX=str(index))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(recorded["index"], index)
            self.assertEqual(recorded["canonical_ids"], sorted(CANONICAL))
            self.assertEqual(sum(phase == "preflight" for _, phase, _ in calls), 1)
            completed = []
            for _, phase, command in calls:
                if phase not in ("list", "preflight"):
                    selector = re.compile(command.removeprefix("--filter ").removesuffix(" --no-parallel"))
                    completed.extend(name for name in CANONICAL if selector.search(name + "/fixture"))
            self.assertCountEqual(completed, recorded["selected_ids"] + recorded["backlinks"])
            observed.extend(completed)
        self.assertCountEqual(observed, CANONICAL)

    def test_real_discovery_prologue_preserves_the_inventory(self):
        result, _, recorded = self.run_fixture(
            real_plan=True, FIXTURE_DISCOVERY=DISCOVERY_PROLOGUE + "\n".join(CANONICAL) + "\n"
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(recorded["canonical_ids"], sorted(CANONICAL))

    def test_discovery_accepts_no_other_non_inventory_bytes(self):
        inventory = "\n".join(CANONICAL) + "\n"
        for case, output in (
            ("duplicate prologue", DISCOVERY_PROLOGUE * 2 + inventory),
            ("misplaced prologue", inventory + DISCOVERY_PROLOGUE),
            ("altered prologue", DISCOVERY_PROLOGUE.replace("\n", "\r\n") + inventory),
            ("unknown diagnostic", DISCOVERY_PROLOGUE + "unknown diagnostic\n" * 8 + inventory),
            ("blank inventory line", DISCOVERY_PROLOGUE + "\n" + inventory),
            ("unterminated identifier", DISCOVERY_PROLOGUE + inventory.removesuffix("\n")),
        ):
            with self.subTest(case=case):
                result, calls, recorded = self.run_fixture(real_plan=True, FIXTURE_DISCOVERY=output)
                self.assertEqual(result.returncode, 3, result.stderr)
                self.assertIn("outside the canonical test inventory", result.stderr)
                self.assertLessEqual(result.stderr.count("Unexpected discovery line:"), 5)
                self.assertEqual(calls, [["host", "list", "--list-tests"]])
                self.assertIsNone(recorded)

    def test_real_planner_rejects_duplicate_identifiers_after_the_prologue(self):
        result, calls, recorded = self.run_fixture(
            real_plan=True,
            FIXTURE_DISCOVERY=DISCOVERY_PROLOGUE + "\n".join((*CANONICAL, PREFLIGHT)) + "\n",
        )
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("duplicate test identifier", result.stderr)
        self.assertEqual(calls, [["host", "list", "--list-tests"]])
        self.assertIsNone(recorded)

    def test_unrecognized_discovery_line_cannot_drop_a_test(self):
        result, calls, recorded = self.run_fixture(
            real_plan=True, FIXTURE_IDENTIFIERS="\n".join((*CANONICAL, "Unexpected test format"))
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unexpected test format", result.stderr)
        self.assertEqual(calls, [["host", "list", "--list-tests"]])
        self.assertIsNone(recorded)

    def test_same_repository_pr_can_run_but_a_fork_cannot(self):
        result, calls, recorded = self.run_fixture(head_repo_id=1310071245)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["plan", "record", "ordinary", "0"], calls)
        self.assertEqual(recorded, list(CANONICAL[1:]))

        result, calls, recorded = self.run_fixture(head_repo_id=123)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(calls, [])
        self.assertIsNone(recorded)

    def test_other_indexes_keep_preflight_but_do_not_run_backlinks(self):
        for graph, candidate in (("repeat", None), ("enhanced", "1")):
            with self.subTest(graph=graph):
                result, calls, recorded = self.run_fixture(
                    FLECK_CI_SHARD_INDEX="4", FLECK_CI_SHARD_GRAPH=graph,
                    FLECK_ENHANCED_CANDIDATE=candidate,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual([call[1] for call in calls[:4]], [
                    "list", "select", "preflight", "shard-1",
                ])
                self.assertEqual(calls[-1], ["plan", "record", graph, "4"])
                self.assertEqual(recorded, list(CANONICAL[1:]))

    def test_a_failed_phase_or_wrong_batch_count_does_not_record(self):
        for overrides, status, last in (
            ({"FIXTURE_FAIL_PHASE": "backlinks"}, 37, "backlinks"),
            ({"FIXTURE_FAIL_PHASE": "preflight"}, 37, "preflight"),
            ({"FIXTURE_WRONG_COUNT_PHASE": "preflight"}, 1, "preflight"),
            ({"FIXTURE_FAIL_PHASE": "shard-2"}, 37, "shard-2"),
            ({"FIXTURE_WRONG_COUNT_PHASE": "shard-2"}, 1, "shard-2"),
            ({"FIXTURE_EMPTY_PHASE": "shard-2"}, 1, "shard-2"),
            ({"FIXTURE_PLAN_MODE": "error"}, 39, "select"),
            ({"FIXTURE_PLAN_MODE": "empty"}, 3, "select"),
        ):
            with self.subTest(overrides=overrides):
                result, calls, recorded = self.run_fixture(**overrides)
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertEqual(calls[-1][1], last)
                self.assertIsNone(recorded)

    def test_invalid_shard_configuration_fails_before_test_discovery(self):
        for overrides in (
            {"FLECK_CI_SHARD_INDEX": None}, {"FLECK_CI_SHARD_GRAPH": None},
            {"FLECK_CI_SHARD_RECEIPT": None}, {"FLECK_CI_SHARD_INDEX": "5"},
            {"FLECK_CI_SHARD_GRAPH": "other"}, {"FLECK_CI_SHARD_RECEIPT": "relative.json"},
            {"identifier_regex": FOCUSED, "FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR": None},
            {"FLECK_PERF_RUN": "1"}, {"FLECK_PERF_PREBUILT_RECEIPT": "/tmp/prebuilt.json"},
            {"target_selected": "1"}, {"FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR": None},
            {"FLECK_CI_SHARD_GRAPH": "enhanced"}, {"FLECK_ENHANCED_CANDIDATE": "1"},
            {"GITHUB_ACTIONS": "false"}, {"GITHUB_EVENT_NAME": "push"},
            {"GITHUB_EVENT_NAME": "merge_group"}, {"GITHUB_EVENT_NAME": "pull_request"},
            {"FLECK_CI_PARALLEL_TRIAL": None}, {"FLECK_CI_PARALLEL_TRIAL": "true"},
            {"FLECK_NATIVE_CAPTURE_QA": "1"}, {"FLECK_TEST_APPKIT_HOST_APP_PATH": "/test.app"},
        ):
            with self.subTest(overrides=overrides):
                result, calls, recorded = self.run_fixture(**overrides)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertEqual(calls, [])
                self.assertIsNone(recorded)
