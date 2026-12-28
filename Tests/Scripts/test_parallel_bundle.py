import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


VALIDATOR = Path(__file__).resolve().parents[2] / "Scripts/validate-macos.sh"


class ParallelBundleTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="fleck-parallel-bundle-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        for directory in ("Scripts", "bin"):
            (self.root / directory).mkdir()
        self.validator = self.root / "Scripts" / VALIDATOR.name
        shutil.copyfile(VALIDATOR, self.validator)
        self.log = self.root / "gates"
        self.stub("bin/sw_vers", "printf '14.0\\n'")
        for tool in ("swift", "xcodebuild", "xcode-select"):
            self.stub(f"bin/{tool}", "exit 0")
        self.stub("Scripts/run-nonempty-swift-tests.sh", """
[[ $# == 1 && "$1" == '^.+$' ]]
/bin/mkdir -p .build
printf 'tests\\n' >> "$GATE_LOG"
""")
        self.stub("Scripts/build-fleck-app.sh", """
[[ $# == 2 && "$1" == '--result-file' && ! -e "$2" ]]
printf 'package\\n' >> "$GATE_LOG"
exit 37
""")

    def stub(self, relative, body):
        path = self.root / relative
        path.write_text(f"#!/bin/bash\nset -euo pipefail\n{body}\n", encoding="utf-8")
        path.chmod(0o755)

    def invoke(self, *args, **environment):
        if self.log.exists():
            self.log.unlink()
        return subprocess.run(
            ["/bin/bash", str(self.validator), *args],
            env={
                "PATH": f"{self.root / 'bin'}:/usr/bin:/bin",
                "GATE_LOG": str(self.log),
                **environment,
            },
            capture_output=True,
            text=True,
            check=False,
        )

    def assert_rejected(self, result, message):
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn(message, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertFalse(self.log.exists())

    def test_bundle_only_requires_explicit_trial_value(self):
        for trial in (None, "0", "true"):
            with self.subTest(trial=trial):
                environment = {} if trial is None else {"FLECK_CI_PARALLEL_TRIAL": trial}
                result = self.invoke("--bundle-only", **environment)
                self.assert_rejected(result, "FLECK_CI_PARALLEL_TRIAL=1")

    def test_invalid_arguments_are_rejected_even_in_trial(self):
        for args in (("--unknown",), ("--bundle-only", "extra")):
            with self.subTest(args=args):
                self.assert_rejected(self.invoke(*args, FLECK_CI_PARALLEL_TRIAL="1"), "usage:")

    def test_bundle_only_keeps_ordinary_release_guard(self):
        result = self.invoke(
            "--bundle-only", FLECK_CI_PARALLEL_TRIAL="1", FLECK_ENHANCED_CANDIDATE=""
        )
        self.assert_rejected(result, "unset FLECK_ENHANCED_CANDIDATE")

    @unittest.skipUnless(sys.platform == "darwin", "validator uses macOS stat")
    def test_bundle_only_skips_just_swift_tests_before_packaging(self):
        for args, environment, gates in (
            ((), {}, ["tests", "package"]),
            ((), {"FLECK_CI_PARALLEL_TRIAL": "1"}, ["tests", "package"]),
            (("--bundle-only",), {"FLECK_CI_PARALLEL_TRIAL": "1"}, ["package"]),
        ):
            with self.subTest(args=args, environment=environment):
                self.assertFalse((self.root / ".build").exists())
                result = self.invoke(*args, **environment)
                self.assertEqual(result.returncode, 37, result.stderr)
                self.assertEqual(self.log.read_text(encoding="utf-8").splitlines(), gates)
                self.assertEqual("--- Tests ---" in result.stdout, "tests" in gates)
                self.assertIn("--- Release build ---", result.stdout)
                self.assertEqual(list((self.root / ".build").iterdir()), [])
                (self.root / ".build").rmdir()

    @unittest.skipUnless(sys.platform == "darwin", "validator requires macOS")
    def test_unsafe_build_root_is_rejected_before_tests_or_packaging(self):
        build_root = self.root / ".build"
        directory = self.root / "other-directory"
        missing = self.root / "missing-directory"
        directory.mkdir()
        for target in (None, directory, missing):
            if target is None:
                build_root.write_text("keep\n", encoding="utf-8")
            else:
                build_root.symlink_to(target, target_is_directory=True)
            try:
                for args in ((), ("--bundle-only",)):
                    with self.subTest(target=target, args=args):
                        result = self.invoke(*args, FLECK_CI_PARALLEL_TRIAL="1")
                        self.assert_rejected(result, "build root must be a non-symlink directory")
                if target is None:
                    self.assertEqual(build_root.read_text(encoding="utf-8"), "keep\n")
                else:
                    self.assertEqual(build_root.readlink(), target)
            finally:
                build_root.unlink()
        self.assertEqual(list(directory.iterdir()), [])
        self.assertFalse(missing.exists())


if __name__ == "__main__":
    unittest.main()
