from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/ci-parallel-checks.sh"
EDITION_TEST = "Tests/Scripts/test_release_editions.py"
EDITION_GATE = "Scripts/test-release-edition-gates.sh"
PYTHON_TEST = ("python3", "-B", "-m", "unittest", "discover", "-s", "Tests/Scripts", "-p")
IDENTITY_TEST = (*PYTHON_TEST, "test_build_identity.py")
IDENTITY_CHECK = ("python3", "-B", "Scripts/fleck-build-identity.py", "check")
APP = "/synthetic/Fleck Fixture.app"
STUB = """#!/bin/bash
set -eu
name="${0##*/}"
{
  printf '%s' "$name"
  for argument; do printf '\\t%s' "$argument"; done
  printf '\\n'
} >> "$LOG"
[[ "$name" != "$FAIL_COMMAND" ]] || exit 42
[[ ! ${FLECK_ENHANCED_CANDIDATE+x} ]]
case "$name:${1:-}" in
  build-fleck-app.sh:--result-file) printf '%s\\n' "$FIXTURE_APP" > "$2" ;;
  fleck-build-identity.py:read-result) cat "$5" ;;
  validate-macos.sh:--bundle-only) [[ ! ${FLECK_APP+x} ]] ;;
  python3:-B)
    if [[ "${*: -1}" == test_validate_perf_prebuilt.py ]]; then
      [[ ! ${FLECK_PERF_RUN+x} && ! ${FLECK_PERF_PREBUILT_RECEIPT+x} ]]
    fi
    ;;
esac
"""


class ParallelChecksTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve() / "fake checkout"
        (self.root / "Scripts").mkdir(parents=True)
        shutil.copy2(SCRIPT, self.root / "Scripts")
        self.log = self.root / "commands.log"
        for command in ("bash", "dirname", "mkdir", "cat"):
            path = self.root / "bin" / command
            path.parent.mkdir(exist_ok=True)
            path.symlink_to(shutil.which(command))
        for path in (
            "bin/python3", "bin/swift", "Scripts/fleck-build-identity.py",
            "Scripts/audit-agent-boundary.sh", "Scripts/build-fleck-app.sh",
            "Scripts/check-release-size.sh", "Scripts/test-release-model-asset-exclusion.sh",
            "Scripts/validate-macos.sh", "Scripts/test-nonempty-swift-test-runners.sh",
            "Tests/Scripts/audit-agent-boundary.test.sh", "Tests/Scripts/build-fleck-app-symbols.test.sh",
            "Tests/Scripts/validate-macos-no-launch.test.sh", "Tests/Scripts/prebuilt-perf-wrapper.test.sh",
        ):
            self.write_stub(path)

    def write_stub(self, path):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(STUB, encoding="utf-8")
        target.chmod(0o755)

    def run_lane(self, *arguments, fail_command=""):
        self.log.unlink(missing_ok=True)
        result = subprocess.run(
            (self.root / "Scripts" / SCRIPT.name, *arguments),
            cwd=self.root.parent,
            env={
                "PATH": str(self.root / "bin"),
                "LOG": str(self.log),
                "FAIL_COMMAND": fail_command,
                "FIXTURE_APP": APP,
                "FLECK_ENHANCED_CANDIDATE": "unexpected",
                "FLECK_APP": "untrusted fixture path",
                "FLECK_PERF_RUN": "unexpected",
                "FLECK_PERF_PREBUILT_RECEIPT": "unexpected",
            },
            capture_output=True,
            text=True,
        )
        commands = (
            [tuple(line.split("\t")) for line in self.log.read_text().splitlines()]
            if self.log.exists() else []
        )
        return result, commands

    def test_package_keeps_ordinary_release_gates_and_audits_receipt_app(self):
        result, commands = self.run_lane("package")
        self.assertEqual(result.returncode, 0, result.stderr)
        receipt = str(self.root / ".build/ci-development-result/build-result.json")
        self.assertEqual(commands, [
            IDENTITY_TEST,
            (*PYTHON_TEST, "test_build_inputs.py"),
            (*PYTHON_TEST, "test_ci_docs_path.py"),
            IDENTITY_CHECK,
            ("swift", "build", "-c", "release", "--product", "Fleck"),
            ("swift", "build", "-c", "release", "--product", "fleck-agent"),
            ("audit-agent-boundary.test.sh",),
            ("audit-agent-boundary.sh",),
            ("build-fleck-app-symbols.test.sh",),
            ("build-fleck-app.sh", "--result-file", receipt),
            ("fleck-build-identity.py", "read-result", "--repo", str(self.root),
             "--result-file", receipt, "--flavor", "development"),
            ("check-release-size.sh", APP),
            ("test-release-model-asset-exclusion.sh",),
        ])
        result, attempted = self.run_lane("package", fail_command="fleck-build-identity.py")
        self.assertEqual(result.returncode, 42, result.stderr)
        self.assertEqual(attempted, commands[:-2])

    def test_release_edition_gates_are_paired_and_required_when_present(self):
        for path in (EDITION_TEST, EDITION_GATE):
            with self.subTest(present=path):
                self.write_stub(path)
                result, _ = self.run_lane("package")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("release-edition", result.stderr)
                (self.root / path).unlink()
        self.write_stub(EDITION_TEST)
        self.write_stub(EDITION_GATE)
        result, commands = self.run_lane("package")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn((*PYTHON_TEST, "test_release_editions.py"), commands)
        self.assertIn(("test-release-edition-gates.sh",), commands)
        result, _ = self.run_lane("package", fail_command="test-release-edition-gates.sh")
        self.assertEqual(result.returncode, 42, result.stderr)

    def test_bundle_runs_only_identity_no_launch_and_bundle_validation(self):
        result, commands = self.run_lane("bundle")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(commands, [
            IDENTITY_TEST,
            IDENTITY_CHECK,
            ("validate-macos-no-launch.test.sh",),
            ("validate-macos.sh", "--bundle-only"),
        ])

    def test_tooling_runs_all_four_checks_and_preserves_failure(self):
        result, commands = self.run_lane("tooling")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(commands, [
            (*PYTHON_TEST, "test_validate_perf_prebuilt.py"),
            ("prebuilt-perf-wrapper.test.sh",),
            (*PYTHON_TEST, "test_appkit_preflight.py"),
            ("test-nonempty-swift-test-runners.sh",),
        ])
        result, attempted = self.run_lane("tooling", fail_command="prebuilt-perf-wrapper.test.sh")
        self.assertEqual(result.returncode, 42, result.stderr)
        self.assertEqual(attempted, commands[:2])

    def test_invalid_arguments_do_not_run_commands(self):
        for arguments in ((), ("unknown",), ("package", "tooling")):
            with self.subTest(arguments=arguments):
                result, commands = self.run_lane(*arguments)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn("usage:", result.stderr)
                self.assertEqual(commands, [])
