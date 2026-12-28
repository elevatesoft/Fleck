import re
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = ROOT / ".github/workflows/ci.yml"
GUARD = ROOT / "Scripts/check-ci-contract.py"
SWIFT_FIXTURE = ROOT / "Tests/FleckAppTests/AppKitEditorTests.swift"
EDITION_TESTS = ("Tests/Scripts/test_release_editions.py", "Scripts/test-release-edition-gates.sh")


def job_block(contents, job_id):
    match = re.search(rf"^  {re.escape(job_id)}:\n", contents, re.M)
    if match is None:
        raise AssertionError(f"missing CI job: {job_id}")
    following = re.search(r"^  [A-Za-z0-9_-]+:\n", contents[match.end():], re.M)
    end = match.end() + following.start() if following else len(contents)
    return contents[match.start():end]


def step_block(contents, name):
    match = re.search(rf"^      - name: {re.escape(name)}\n", contents, re.M)
    if match is None:
        raise AssertionError(f"missing CI step: {name}")
    following = re.search(r"^      - name: ", contents[match.end():], re.M)
    end = match.end() + following.start() if following else len(contents)
    return contents[match.start():end]


class CiContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workflow = WORKFLOW.read_text(encoding="utf-8")
        cls.swift_fixture = SWIFT_FIXTURE.read_text(encoding="utf-8")

    def run_guard(self, workflow, swift_fixture=None, edition_tests=None):
        with tempfile.TemporaryDirectory(prefix="fleck-ci-contract-") as directory:
            root = Path(directory)
            (root / ".github/workflows").mkdir(parents=True)
            (root / "Tests/FleckAppTests").mkdir(parents=True)
            (root / ".github/workflows/ci.yml").write_text(workflow, encoding="utf-8")
            (root / "Tests/FleckAppTests/AppKitEditorTests.swift").write_text(
                self.swift_fixture if swift_fixture is None else swift_fixture,
                encoding="utf-8",
            )
            if edition_tests is None:
                edition_tests = [path for path in EDITION_TESTS if (ROOT / path).is_file()]
            for path in edition_tests:
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).touch()
            return subprocess.run(
                [sys.executable, "-B", str(GUARD), str(root)],
                capture_output=True,
                text=True,
                check=False,
            )

    def assert_rejected(self, workflow, expected, swift_fixture=None):
        result = self.run_guard(workflow, swift_fixture)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(expected, result.stdout + result.stderr)

    def test_guard_accepts_current_workflow(self):
        result = self.run_guard(self.workflow)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_release_projection_requires_both_edition_checks(self):
        step = (
            "      - name: Test release edition gates\n"
            "        run: |\n"
            "          python3 -B -m unittest discover -s Tests/Scripts -p test_release_editions.py\n"
            "          Scripts/test-release-edition-gates.sh\n"
        )
        anchor = "      - name: Verify ordinary source remained pinned\n"
        base = self.workflow.replace(step, "")
        release = base.replace(anchor, step + anchor)
        result = self.run_guard(release, edition_tests=EDITION_TESTS)
        self.assertEqual(result.returncode, 0, result.stderr)
        for workflow, files in ((base, EDITION_TESTS), (release, EDITION_TESTS[:1]), (release, ())):
            with self.subTest(files=files):
                self.assertNotEqual(self.run_guard(workflow, edition_tests=files).returncode, 0)

    def test_guard_rejects_contract_drift(self):
        upload = step_block(
            self.workflow, "Upload synthetic Vocabulary test failures"
        )
        detector = job_block(self.workflow, "detect-changes")
        detector_step = step_block(
            detector, "Check full-route CI contract and portable script tests"
        )
        mutations = (
            (
                "homebrew removed",
                self.workflow.replace(
                    '      FLECK_TEST_APPKIT_WATCHDOG_SECONDS: "1800"\n'
                    '      HOMEBREW_NO_AUTO_UPDATE: "1"\n'
                    "    steps:\n",
                    '      FLECK_TEST_APPKIT_WATCHDOG_SECONDS: "1800"\n    steps:\n',
                    1,
                ),
                "macos-build must set HOMEBREW_NO_AUTO_UPDATE once",
            ),
            (
                "detector step removed",
                self.workflow.replace(detector_step, "", 1),
                "full-route detector contract step must occur exactly once",
            ),
            (
                "watchdog changed",
                self.workflow.replace('WATCHDOG_SECONDS: "1800"', 'WATCHDOG_SECONDS: "4800"', 1),
                "AppKit watchdog changed",
            ),
            (
                "runner checks removed",
                self.workflow.replace("          Scripts/test-nonempty-swift-test-runners.sh\n", "", 1),
                "CI performance tooling step omitted",
            ),
            (
                "failure evidence removed",
                self.workflow.replace(upload, "", 1),
                "CI Enhanced failure evidence changed",
            ),
            (
                "cache added to ordinary lane",
                self.workflow.replace(
                    "      - name: Test packaged app symbol stripping\n",
                    "      - name: Cache\n        uses: actions/cache@v4\n"
                    "      - name: Test packaged app symbol stripping\n",
                    1,
                ),
                "must not transfer caches or artifacts",
            ),
            (
                "arbitrary baseline edit",
                self.workflow.replace(
                    "      - name: Toolchain\n",
                    "      # drift\n      - name: Toolchain\n",
                    1,
                ),
                "CI changed outside the declared qualification",
            ),
            (
                "trailing content after qualification",
                self.workflow + "# drift\n",
                "qualification job must remain the final workflow content",
            ),
        )
        for name, mutated, expected in mutations:
            with self.subTest(mutation=name):
                self.assertNotEqual(mutated, self.workflow, name)
                self.assert_rejected(mutated, expected)
        with self.subTest(mutation="capture fixture changed"):
            self.assert_rejected(
                self.workflow,
                "strict native capture test body changed",
                self.swift_fixture.replace(
                    "try await captureHostedGlassAndSolidMenuPanels()",
                    "try await captureHostedGlassAndSolidMenuPanels() // drift",
                    1,
                ),
            )


if __name__ == "__main__":
    unittest.main()
