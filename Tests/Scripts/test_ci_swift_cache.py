import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "Scripts/ci-swift-cache.sh"
RUNNER = (SCRIPT.parent / "run-swift-tests-with-appkit-host.sh").read_text()
SWIFT_HELP = """\
  --scratch-path <path>
  --force-resolved-versions, --disable-automatic-resolution
  --build-tests
  -Xswiftc <flag>
"""
DRIVER_HELP = """\
  -driver-print-jobs
  -explicit-module-build
  -cache-compile-job
  -cas-path <path>
  -Rcache-compile-job
"""
MOCK_SWIFT = r"""#!/bin/bash
set -eu
printf '%s\n' "$*" >> "$TRACE"
[[ "$*" == 'build --help-hidden' ]] || exit 71
printf '%s' "$SWIFT_HELP"
"""
MOCK_SWIFTC = r"""#!/bin/bash
set -eu
printf '%s\n' "$1" >> "$TRACE"
case "$1" in
  -help-hidden) printf '%s' "$DRIVER_HELP"; exit ;;
  -driver-print-jobs) ;;
  *) exit 72 ;;
esac
(( $# == 15 )) || exit 73
[[ "$2 $3 $4 $5 $6 $8 $9 ${10} ${11} ${14}" \
  == '-c -parse-stdlib -module-name CacheProbe -module-cache-path -explicit-module-build -cache-compile-job -Rcache-compile-job -cas-path -o' ]] || exit 73
[[ "$7" == "$TMPDIR/modules" && "${12}" == "$TMPDIR/cas" &&
   "${13}" == "$TMPDIR/Probe.swift" && "${15}" == "$TMPDIR/Probe.o" &&
   -f "${13}" && ! -e "${12}" && "$HOME" == "$TMPDIR/home" ]] || exit 74
mkdir "${12}"
case "$DRIVER_RESULT" in
  no-job) ;;
  no-cache) printf '%s\n' 'swift-frontend -frontend -c -primary-file Probe.swift' ;;
  split) printf '%s\n' 'swift-frontend -frontend -c -primary-file Probe.swift' \
    'swift-frontend -frontend -cache-compile-job -Rcache-compile-job -cas-path cas' ;;
  error) exit 77 ;;
  *) printf '%s\n' 'swift-frontend -frontend -c -primary-file Probe.swift -cache-compile-job -Rcache-compile-job -cas-path cas' ;;
esac
"""


class SwiftCacheTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="fleck swift cache ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.package = self.root / "package"
        self.package.mkdir()
        (self.package / "Package.swift").write_text("// synthetic manifest\n")
        (self.package / "Package.resolved").write_text('{"pins":[]}\n')
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.scratch = self.root / "tmp"
        self.scratch.mkdir()
        self.trace = self.root / "trace"
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:/usr/bin:/bin",
            TMPDIR=str(self.scratch),
            TRACE=str(self.trace),
            SWIFT_HELP=SWIFT_HELP,
            DRIVER_HELP=DRIVER_HELP,
            DRIVER_RESULT="cache",
        )
        for name, body in (("swift", MOCK_SWIFT), ("swiftc", MOCK_SWIFTC)):
            path = self.bin / name
            path.write_text(body)
            path.chmod(0o755)

    def run_script(self, *args):
        return subprocess.run(
            ["/bin/bash", SCRIPT, *args], env=self.env, cwd=self.root,
            text=True, capture_output=True,
        )

    def key(self, toolchain="Swift 6.3 / Xcode 26", environment="macOS ARM64", graph="ordinary debug"):
        result = self.run_script("key", self.package, toolchain, environment, graph)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertRegex(result.stdout, r"^fleck-swift-cas-v1(?:-[0-9a-f]{64}){5}\n$")
        return result.stdout

    def test_key_is_deterministic_and_partitions_all_inputs(self):
        key = self.key()
        self.assertEqual(self.key(), key)
        self.assertNotEqual(self.key(toolchain="different compiler"), key)
        self.assertNotEqual(self.key(environment="different image"), key)
        self.assertNotEqual(self.key(graph="enhanced debug"), key)
        (self.package / "Package.swift").write_text("// changed manifest\n")
        changed = self.key()
        self.assertNotEqual(changed, key)
        (self.package / "Package.resolved").write_text('{"pins":[1]}\n')
        self.assertNotEqual(self.key(), changed)
        self.assertFalse(self.trace.exists())

    def test_key_rejects_missing_or_linked_inputs_without_output(self):
        lock = self.package / "Package.resolved"
        lock.unlink()
        for linked in (False, True):
            with self.subTest(linked=linked):
                if linked:
                    lock.symlink_to(self.package / "Package.swift")
                result = self.run_script("key", self.package, "toolchain", "environment", "graph")
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertIn("Package.resolved", result.stderr)

    def test_probe_only_prints_jobs_and_cleans_its_private_cas(self):
        result = self.run_script("probe")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "driver-candidate\n")
        self.assertEqual(self.trace.read_text().splitlines(), [
            "-help-hidden", "build --help-hidden", "-driver-print-jobs",
        ])
        self.assertEqual(list(self.scratch.iterdir()), [])

    def test_missing_exact_help_flag_is_unsupported_without_planning(self):
        for key, flag in (("SWIFT_HELP", "--disable-automatic-resolution"),
                          ("DRIVER_HELP", "-cache-compile-job")):
            with self.subTest(flag=flag):
                original = self.env[key]
                self.env[key] = original.replace(flag, f"{flag}-unrelated")
                result = self.run_script("probe")
                self.env[key] = original
                self.assertEqual(result.returncode, 3, result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertIn(flag, result.stderr)
                self.assertNotIn("-driver-print-jobs", self.trace.read_text())
                self.assertEqual(list(self.scratch.iterdir()), [])

    def test_cache_flags_are_confined_to_opted_in_shard_builds(self):
        start = RUNNER.index("if (( ci_shard )) && [[")
        flags = RUNNER[start:RUNNER.index("if (( prebuilt_mode )); then", start)]
        script = ('set -euo pipefail\nbuild_arguments=(build --build-tests --disable-automatic-resolution)\n'
                  + flags + '\nprintf "%s\\n" "${build_arguments[@]}"')
        cache = self.scratch / "fleck-swift-cas"
        base = ["build", "--build-tests", "--disable-automatic-resolution"]
        for shard, requested in (("0", "1"), ("1", "0"), ("1", "1")):
            with self.subTest(shard=shard, requested=requested):
                env = dict(self.env, ci_shard=shard, FLECK_CI_SWIFT_CAS=requested,
                           RUNNER_TEMP=str(self.scratch))
                result = subprocess.run(["/bin/bash", "-c", script], env=env, text=True, capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                enabled = shard == requested == "1"
                expected = base + ([
                    "-Xswiftc", "-explicit-module-build", "-Xswiftc", "-cache-compile-job",
                    "-Xswiftc", "-cas-path", "-Xswiftc", str(cache), "-Xswiftc", "-Rcache-compile-job"
                ] if enabled else [])
                self.assertEqual(result.stdout.splitlines(), expected)
                self.assertEqual(cache.is_dir(), enabled)
        cache.rmdir()
        cache.symlink_to(self.package, target_is_directory=True)
        result = subprocess.run(["/bin/bash", "-c", script], env=env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("invalid trial compiler cache", result.stderr)

    def test_enhanced_cache_uses_a_stable_but_never_reused_scratch_directory(self):
        enhanced = (SCRIPT.parent / "run-nonempty-enhanced-tests.sh").read_text()
        setup = enhanced[enhanced.index('if [[ "${FLECK_CI_PARALLEL_TRIAL'):enhanced.index("readonly root_lock=")]
        script = 'set -euo pipefail\n' + setup + 'printf "%s\\n" "$scratch"'
        env = dict(self.env, FLECK_CI_PARALLEL_TRIAL="1", FLECK_CI_SHARD_GRAPH="enhanced",
                   GITHUB_ACTIONS="true", RUNNER_TEMP=str(self.scratch))
        normal = subprocess.run(["/bin/bash", "-c", script], env=dict(env, FLECK_CI_SWIFT_CAS="0"),
                                capture_output=True, text=True, check=True)
        self.assertIn("fleck-nonempty-enhanced-tests.", normal.stdout)
        env["FLECK_CI_SWIFT_CAS"] = "1"
        first = subprocess.run(["/bin/bash", "-c", script], env=env, capture_output=True,
                               text=True, check=True)
        parent = self.scratch / "fleck-enhanced-trial"
        self.assertEqual(first.stdout.strip(), str(parent / "build"))
        sentinel = parent / "sentinel"
        sentinel.write_text("retain")
        second = subprocess.run(["/bin/bash", "-c", script], env=env, capture_output=True)
        self.assertNotEqual(second.returncode, 0)
        self.assertEqual(sentinel.read_text(), "retain")

    def test_cache_build_reports_remarks_and_does_not_hide_swift_failure(self):
        start = RUNNER.index('  build_start="$SECONDS"')
        body = RUNNER[start:RUNNER.index('  bin_path="$({', start)]
        script = "set -euo pipefail\nbuild_arguments=(build --build-tests)\n" + body
        (self.bin / "swift").write_text(
            "#!/bin/bash\nprintf 'remark: cache hit\\nremark: cache miss\\n' >&2\nexit \"$STATUS\"\n"
        )
        summary = self.root / "summary"
        env = dict(self.env, package_root=str(self.package), state_dir=str(self.scratch),
                   ci_shard="1", FLECK_CI_SWIFT_CAS="1", ci_shard_graph="repeat",
                   ci_shard_index="3", GITHUB_STEP_SUMMARY=str(summary))
        failed = subprocess.run(["/bin/bash", "-c", script], env=dict(env, STATUS="37"), capture_output=True)
        self.assertEqual(failed.returncode, 37)
        self.assertFalse(summary.exists())
        subprocess.run(["/bin/bash", "-c", script], env=dict(env, STATUS="0"), capture_output=True, check=True)
        self.assertIn("graph=repeat, shard=3", summary.read_text())
        self.assertIn("1 hits, 1 misses", summary.read_text())

    def test_missing_cache_flags_on_primary_compile_are_unsupported(self):
        for variant in ("no-cache", "split"):
            with self.subTest(variant=variant):
                self.env["DRIVER_RESULT"] = variant
                result = self.run_script("probe")
                self.assertEqual(result.returncode, 3, result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertEqual(list(self.scratch.iterdir()), [])

    def test_driver_error_is_not_an_unsupported_fallback(self):
        for variant, diagnostic in (("error", "77"), ("no-job", "primary compile job")):
            with self.subTest(variant=variant):
                self.env["DRIVER_RESULT"] = variant
                result = self.run_script("probe")
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertIn(diagnostic, result.stderr)
                self.assertEqual(list(self.scratch.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
