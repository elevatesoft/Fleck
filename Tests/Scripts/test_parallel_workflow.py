from pathlib import Path
import re
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = ROOT / ".github/workflows/ci-parallel.yml"
EVENT_GATE = (
    "github.event_name == 'pull_request' && github.event.action == 'opened' && "
    "github.repository_id == '1310071245' && github.event.repository.visibility == 'public' && "
    "github.event.pull_request.head.repo.id == github.event.repository.id && "
    "github.event.pull_request.head.ref == 'capy/ci-parallel-pilot-14a07c253d' && "
    "github.event.pull_request.draft == true && "
    "github.event.pull_request.base.ref == 'release-2.0.0' && "
    "github.event.pull_request.base.sha == '14a07c253dfc91661c804ba744c8b6c9651a897b' && "
    "github.run_attempt == '1'"
)
FULL_GATE = (
    "!cancelled() && github.run_attempt == '1' && "
    "needs.detect-changes.result == 'success' && needs.detect-changes.outputs.route == 'full'"
)


class ParallelWorkflowTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        cls.header, jobs = workflow.split("\njobs:\n", 1)
        sections = re.split(r"^  ([a-z-]+):\n", jobs, flags=re.M)
        cls.jobs = dict(zip(sections[1::2], sections[2::2]))

    def condition(self, job):
        match = re.search(
            r"^    if: (?:>-\n)?\s*\$\{\{\s*(.*?)\s*\}\}",
            self.jobs[job],
            flags=re.M | re.S,
        )
        self.assertIsNotNone(match, job)
        return " ".join(match.group(1).split())

    def test_only_the_first_attempt_of_the_pinned_draft_opening_is_eligible(self):
        trigger = self.header.split("\non:\n", 1)[1].split("\npermissions:\n", 1)[0]
        self.assertEqual(
            trigger, "  pull_request:\n    types: [opened]\n    branches: [release-2.0.0]\n",
        )
        self.assertEqual(self.condition("detect-changes"), EVENT_GATE)
        for job in ("swift-shards", "macos-checks"):
            with self.subTest(job=job):
                self.assertIn("\n    needs: detect-changes\n", self.jobs[job])
                self.assertEqual(self.condition(job), FULL_GATE)
        self.assertEqual(self.condition("parallel-proof"), f"always() && {EVENT_GATE}")
        self.assertIn("Scripts/ci-docs-path.py classify", self.jobs["detect-changes"])

    def test_checkout_pins_and_least_privilege(self):
        self.assertIn("\npermissions:\n  contents: read\n", self.header)
        self.assertIn('FLECK_CI_PARALLEL_TRIAL: "1"', self.header)
        self.assertEqual(
            set(self.jobs), {"detect-changes", "swift-shards", "macos-checks", "parallel-proof"}
        )
        for job, block in self.jobs.items():
            with self.subTest(job=job):
                runner = "macos-26" if job in ("swift-shards", "macos-checks") else "ubuntu-24.04"
                self.assertIn(f"\n    runs-on: {runner}\n", block)
                checkouts = re.findall(
                    r"^        uses: actions/checkout@([0-9a-f]+)\n        with:\n"
                    r"((?:          [^\n]+\n)+)",
                    block,
                    re.M,
                )
                self.assertEqual(len(checkouts), 1)
                pin, inputs = checkouts[0]
                self.assertEqual(pin, "de0fac2e4500dabe0009e67214ff5f5447ce83dd")
                self.assertIn("persist-credentials: false\n", inputs)
                self.assertIn("ref: ${{ github.sha }}\n", inputs)

    def test_native_lanes_preserve_original_safety_checks(self):
        self.assertIn("FLECK_BUILD_IDENTITY_MODE: ci-unverified", self.header)
        self.assertNotIn("FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR:", self.header)
        baseline = (WORKFLOW.parent / "ci.yml").read_text(encoding="utf-8")
        selector = re.search(r"^  FLECK_EDITOR_PREFLIGHT_SELECTOR: (.+)$", baseline, re.M)
        self.assertIsNotNone(selector)
        shards = self.jobs["swift-shards"]
        self.assertIn('FLECK_NATIVE_CAPTURE_QA: "0"', shards)
        self.assertIn(f"FLECK_TEST_APPKIT_PREFLIGHT_SELECTOR: {selector.group(1)}", shards)
        for line in (
            "sudo -n pmset -a displaysleep 0 sleep 0",
            "matrix.graph == 'enhanced' && '4800' || '1800'",
            "Scripts/test-enhanced-candidate-pin.sh",
            "Scripts/test-enhanced-candidate-lock-preservation.sh",
            "Scripts/check-candidate-release-rejected.sh",
            "git diff --exit-code -- Package.resolved",
            "Strict native screenshot/pixel capture: NOT RUN",
        ):
            with self.subTest(line=line):
                self.assertIn(line, shards)
        for job in ("swift-shards", "macos-checks"):
            with self.subTest(job=job):
                self.assertEqual(self.jobs[job].count('test "$(git rev-parse HEAD)" = "$GITHUB_SHA"'), 2)
                self.assertEqual(self.jobs[job].count('test -z "$(git status --porcelain)"'), 2)

    def test_pilot_is_cold(self):
        workflow = self.header + "".join(self.jobs.values())
        self.assertNotIn("actions/cache", workflow)
        self.assertNotIn("Scripts/ci-swift-cache.sh", workflow)
        self.assertEqual(workflow.count("FLECK_CI_SWIFT_CAS:"), 1)
        self.assertIn('FLECK_CI_SWIFT_CAS: "0"', self.jobs["swift-shards"])

    def test_complete_parallel_matrices_and_receipt_handoff(self):
        shards = self.jobs["swift-shards"]
        checks = self.jobs["macos-checks"]
        proof = self.jobs["parallel-proof"]
        self.assertIn("fail-fast: false\n      matrix:\n", shards)
        self.assertIn("graph: [ordinary, repeat, enhanced]", shards)
        self.assertIn("index: [0, 1, 2, 3, 4]", shards)
        self.assertIn("fail-fast: false\n      matrix:\n        lane: [package, bundle, tooling]", checks)
        self.assertIn('Scripts/ci-parallel-checks.sh "$LANE"', checks)
        for wrapper in ("swift", "enhanced"):
            self.assertIn(f"Scripts/run-nonempty-{wrapper}-tests.sh '^.+$'", shards)
        self.assertIn("FLECK_CI_SHARD_GRAPH: ${{ matrix.graph }}", shards)
        self.assertIn("FLECK_CI_SHARD_INDEX: ${{ matrix.index }}", shards)
        path = "${{ runner.temp }}/fleck-shard-${{ matrix.graph }}-${{ matrix.index }}.json"
        self.assertIn(f"FLECK_CI_SHARD_RECEIPT: {path}", shards)
        self.assertRegex(
            shards,
            r"- name: Upload shard receipt\n"
            r"        if: \$\{\{ success\(\) \}\}\n"
            r"        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a\n"
            r"        with:\n"
            r"          name: parallel-shard-\$\{\{ github.run_attempt \}\}-"
            r"\$\{\{ matrix.graph \}\}-\$\{\{ matrix.index \}\}\n"
            rf"          path: {re.escape(path)}\n"
            r"          if-no-files-found: error\n"
            r"          retention-days: 1\n",
        )
        self.assertRegex(
            shards,
            r"- name: Upload synthetic Enhanced Vocabulary test failures\n"
            r"        if: \$\{\{ failure\(\) && matrix.graph == 'enhanced' \}\}\n"
            r"        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a\n"
            r"        with:\n"
            r"          name: parallel-vocabulary-failures-\$\{\{ github.run_attempt \}\}-\$\{\{ matrix.index \}\}\n"
            r"          path: \$\{\{ runner.temp \}\}/fleck-vocabulary-failures/\n"
            r"          if-no-files-found: ignore\n"
            r"          retention-days: 1\n",
        )
        self.assertIn("needs: [detect-changes, swift-shards, macos-checks]", proof)
        self.assertIn("actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333", proof)
        self.assertIn("pattern: parallel-shard-${{ github.run_attempt }}-*", proof)
        self.assertIn("merge-multiple: false", proof)
        self.assertIn('python3 -B Scripts/ci-shards.py verify --dir "$RUNNER_TEMP/fleck-parallel-receipts"', proof)

    def test_proof_rejects_non_full_or_unsuccessful_dependencies(self):
        proof = self.jobs["parallel-proof"]
        for env, output in (
            ("DETECT_RESULT", "detect-changes.result"),
            ("ROUTE", "detect-changes.outputs.route"),
            ("SHARDS_RESULT", "swift-shards.result"),
            ("CHECKS_RESULT", "macos-checks.result"),
        ):
            self.assertIn(f"{env}: ${{{{ needs.{output} }}}}", proof)
        guard = re.search(
            r"^      - name: Require successful full proof lanes\n"
            r"        run: \|\n((?:          [^\n]+\n)+)",
            proof,
            re.M,
        )
        self.assertIsNotNone(guard)
        script = guard.group(1)
        nominal = {
            "DETECT_RESULT": "success",
            "ROUTE": "full",
            "SHARDS_RESULT": "success",
            "CHECKS_RESULT": "success",
        }
        for override in (
            {},
            {"DETECT_RESULT": "failure"},
            {"ROUTE": "docs"},
            {"ROUTE": ""},
            {"SHARDS_RESULT": "cancelled"},
            {"SHARDS_RESULT": "skipped"},
            {"CHECKS_RESULT": "failure"},
            {"CHECKS_RESULT": ""},
        ):
            with self.subTest(override=override):
                result = subprocess.run(
                    ["/bin/bash", "-eo", "pipefail", "-c", script],
                    env=nominal | override,
                    capture_output=True,
                    check=False,
                )
                self.assertEqual(result.returncode == 0, not override, result.stderr)


if __name__ == "__main__":
    unittest.main()
