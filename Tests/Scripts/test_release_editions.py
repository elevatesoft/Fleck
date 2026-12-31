import base64
from contextlib import redirect_stderr
import io
import json
from pathlib import Path
import plistlib
import runpy
import shutil
import sys
import tempfile
import types
import unittest
from unittest.mock import patch


REPO = Path(__file__).resolve().parents[2]
STABLE_SCRIPT = REPO / "Scripts/fleck-stable-update-package.py"
MANUAL_SCRIPT = REPO / "Scripts/fleck-manual-release.py"
STABLE = runpy.run_path(str(STABLE_SCRIPT))
MANUAL = runpy.run_path(str(MANUAL_SCRIPT))
KEY = base64.b64encode(bytes.fromhex(
    "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"
)).decode()
COMMIT = "a" * 40
TREE = "b" * 40
BUILD_ID = "730d6db4-a83b-4b29-ab77-2beb8a60ac8c"
BUILD_DATE = "2026-12-23T15:00:00Z"
STABLE_FIXTURE_VERSION = "2.0.0"


def stable_fixture_version(_root):
    return STABLE_FIXTURE_VERSION, STABLE_FIXTURE_VERSION


def stable_stamp(**overrides):
    args = dict(
        version="2.0.0", source=COMMIT, tree=TREE, number=10204,
        build_id=BUILD_ID, build_date=BUILD_DATE, public_key=KEY, team_id="AB12CD34EF",
    )
    return STABLE["stable_stamp"](**(args | overrides))


def summary():
    return STABLE["release_summary"](
        "2.0.0", "## In-app summary\n\n### Release\n\n- One change\n")


class StableEditionTests(unittest.TestCase):
    def test_public_plist_requires_the_requested_edition_marker(self):
        check = STABLE["validate_public_plist"]
        base = dict(CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck")
        check(base | {"FleckAppleDictationOnly": True})
        check(base | {"FleckAppleDictationOnly": False}, edition="full")
        for edition, value in (
            ("apple-speech", False), ("apple-speech", 1), ("apple-speech", None),
            ("full", True), ("full", 1), ("full", None),
        ):
            info = base if value is None else base | {"FleckAppleDictationOnly": value}
            with self.subTest(edition=edition, value=value), self.assertRaises(ValueError):
                check(info, edition=edition)
        with self.assertRaises(ValueError):
            check(base | {"FleckAppleDictationOnly": True}, edition="unknown")

    def test_signed_app_checks_the_requested_edition_and_size_gate(self):
        stamp = stable_stamp()
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Fleck 2.0.0 Build 10204.app"
            contents = app / "Contents"
            (contents / "MacOS").mkdir(parents=True)
            (contents / "SharedSupport").mkdir(parents=True)
            (contents / "Resources").mkdir(parents=True)
            (contents / "Frameworks/Sparkle.framework/Versions/B/Resources").mkdir(parents=True)
            (contents / "MacOS/Fleck").write_bytes(b"fixture")
            (contents / "SharedSupport/fleck-agent").write_bytes(b"fixture")
            (contents / "Frameworks/Sparkle.framework/Versions/B/Resources/Info.plist").write_bytes(
                plistlib.dumps({"CFBundleShortVersionString": "2.10.0"}))
            STABLE["write_summary"](app, summary())
            calls = []

            def run(*args):
                calls.append(args)
                if args[:2] == ("/usr/bin/lipo", "-archs"):
                    return "arm64"
                if args[:2] == ("/usr/bin/otool", "-L"):
                    return ("Fleck:\n\t@executable_path/../Frameworks/Sparkle.framework/Versions/B/Sparkle"
                            " (compatibility version 1.0.0, current version 2.10.0)\n")
                return ""

            def write_plist(edition):
                (contents / "Info.plist").write_bytes(plistlib.dumps(
                    {"CFBundleIdentifier": "com.harryjin.fleck", "CFBundleExecutable": "Fleck",
                     "FleckAppleDictationOnly": STABLE["EDITIONS"][edition], **stamp}))

            with patch.dict(STABLE["validate_signed_app"].__globals__, {
                "run": run, "validate_ad_hoc_signatures": lambda *_: None,
            }):
                for edition in ("apple-speech", "full"):
                    write_plist(edition)
                    calls.clear()
                    STABLE["validate_signed_app"](app, stamp, None, "ad-hoc", edition)
                    size_calls = [call for call in calls
                                  if call[0] == REPO / "Scripts/check-release-size.sh"]
                    self.assertEqual(size_calls, [(
                        REPO / "Scripts/check-release-size.sh",
                        *STABLE["release_size_arguments"](edition), app,
                    )])
                self.assertEqual(STABLE["release_size_arguments"]("apple-speech"), ())
                self.assertEqual(STABLE["release_size_arguments"]("full"), ("--edition", "full"))
                write_plist("full")
                with self.assertRaisesRegex(ValueError, "Apple Speech-only"):
                    STABLE["validate_signed_app"](app, stamp, None, "ad-hoc", "apple-speech")
                write_plist("apple-speech")
                with self.assertRaisesRegex(ValueError, "full-edition"):
                    STABLE["validate_signed_app"](app, stamp, None, "ad-hoc", "full")

    def notes_repo(self, root):
        notes = root / "docs/release-notes/2.0.0.md"
        notes.parent.mkdir(parents=True)
        notes.write_text("## In-app summary\n### Release\n- A change\n")
        (root / "VERSION").write_text("2.0.0\n")
        commands = {
            ("rev-parse", "HEAD"): COMMIT,
            ("rev-parse", "refs/remotes/origin/main"): COMMIT,
            ("status", "--porcelain"): "",
            ("remote", "get-url", "origin"): "https://github.com/elevatesoft/Fleck.git",
            ("rev-parse", "HEAD^{tree}"): TREE,
        }
        return commands

    def test_stamp_notes_requires_the_matching_edition(self):
        main = STABLE["main"]
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)
            commands = self.notes_repo(repo)
            app = repo / "Fleck 2.0.0 Build 10204.app"
            resource = app / STABLE["NOTES_PATH"]
            resource.parent.mkdir(parents=True)
            plist = app / "Contents/Info.plist"
            base = dict(
                CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck",
                CFBundleShortVersionString="2.0.0", FleckVersion="2.0.0",
                CFBundleVersion=STABLE["IDENTITY"]["bundle_version"](10204),
                FleckBuildFlavor="public-stable",
            )
            for edition, value in (("apple-speech", True), ("full", False)):
                argv = [str(STABLE_SCRIPT), "stamp-notes", "--app", str(app),
                        "--source-commit", COMMIT, "--build-number", "10204",
                        "--edition", edition]
                plist.write_bytes(plistlib.dumps(base | {"FleckAppleDictationOnly": value}))
                with patch.object(sys, "argv", argv), patch.dict(main.__globals__, {
                    "SCRIPTS": repo / "Scripts", "run": lambda *args: commands[args[3:]],
                }):
                    main()
                self.assertTrue(resource.exists())
                resource.unlink()
                other = "full" if edition == "apple-speech" else "apple-speech"
                argv[-1] = other
                with patch.object(sys, "argv", argv), patch.dict(main.__globals__, {
                    "SCRIPTS": repo / "Scripts", "run": lambda *args: commands[args[3:]],
                }), self.assertRaises(ValueError):
                    main()
                self.assertFalse(resource.exists())

    def test_stamp_requires_the_matching_edition_and_writes_the_full_stamp(self):
        main = STABLE["main"]
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)
            commands = self.notes_repo(repo)
            app = repo / "Fleck 2.0.0 Build 10204.app"
            (app / "Contents/Resources").mkdir(parents=True)
            plist = app / "Contents/Info.plist"
            staged = dict(
                CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck",
                FleckAppleDictationOnly=False, **STABLE["POLICY"],
            )
            argv = [str(STABLE_SCRIPT), "stamp", "--app", str(app),
                    "--source-commit", COMMIT, "--build-number", "10204",
                    "--build-id", BUILD_ID, "--build-date", BUILD_DATE,
                    "--public-key", KEY, "--signing-profile", "ad-hoc", "--edition", "full"]
            with patch.object(sys, "argv", argv), patch.dict(main.__globals__, {
                "SCRIPTS": repo / "Scripts", "run": lambda *args: commands[args[3:]],
            }):
                plist.write_bytes(plistlib.dumps(staged))
                main()
                stamped = plistlib.loads(plist.read_bytes())
                self.assertIs(stamped["FleckAppleDictationOnly"], False)
                self.assertEqual(stamped["FleckBuildFlavor"], "public-stable")
                self.assertEqual(stamped["SUFeedURL"], STABLE["FEED_URL"])
                self.assertTrue((app / STABLE["NOTES_PATH"]).exists())
                for edition, value in (("apple-speech", False), ("full", True)):
                    (app / STABLE["NOTES_PATH"]).unlink(missing_ok=True)
                    plist.write_bytes(plistlib.dumps(staged | {"FleckAppleDictationOnly": value}))
                    argv[-1] = edition
                    with self.assertRaises(ValueError):
                        main()
                    self.assertFalse((app / STABLE["NOTES_PATH"]).exists())

    def test_invalid_edition_is_rejected_before_reading_the_checkout(self):
        main = STABLE["main"]
        argv = [str(STABLE_SCRIPT), "stamp-notes", "--app", "unused",
                "--source-commit", COMMIT, "--build-number", "10204", "--edition", "unknown"]
        with patch.object(sys, "argv", argv), redirect_stderr(io.StringIO()), \
                patch.dict(main.__globals__, {"run": lambda *_: self.fail("accessed checkout")}), \
                self.assertRaises(SystemExit):
            main()


class ManualEditionTests(unittest.TestCase):
    def setUp(self):
        self.identity = {
            "buildNumber": 358, "buildID": BUILD_ID, "buildDate": BUILD_DATE,
            "sourceCommit": COMMIT, "sourceTree": TREE,
        }
        self.plist = {
            "CFBundleIdentifier": "com.harryjin.fleck",
            "CFBundleExecutable": "Fleck",
            "SUEnableAutomaticChecks": False,
        }

    def test_manual_plist_marks_the_requested_edition(self):
        self.assertIs(MANUAL["manual_plist"](self.plist, self.identity)["FleckAppleDictationOnly"], True)
        full = MANUAL["manual_plist"](self.plist, self.identity, "full")
        self.assertIs(full["FleckAppleDictationOnly"], False)
        self.assertEqual(full["FleckBuildFlavor"], "public-stable")
        self.assertIs(full["FleckDevelopmentAccess"], False)
        with self.assertRaises(ValueError):
            MANUAL["manual_plist"](self.plist, self.identity, "unknown")

    def test_sparkle_stage_plist_marks_the_requested_edition(self):
        base = MANUAL["STABLE"]["POLICY"] | self.plist
        self.assertEqual(MANUAL["sparkle_stage_plist"](base),
                         base | {"FleckAppleDictationOnly": True})
        self.assertEqual(MANUAL["sparkle_stage_plist"](base, "full"),
                         base | {"FleckAppleDictationOnly": False})
        with self.assertRaises(ValueError):
            MANUAL["sparkle_stage_plist"](base, "unknown")

    def test_full_edition_requires_the_pinned_fluidaudio_notices(self):
        verify = MANUAL["verify_library_notices"]
        with tempfile.TemporaryDirectory() as temp:
            scratch = Path(temp).resolve()
            checkout = scratch / "checkouts/FluidAudio"
            (checkout / "ThirdPartyLicenses").mkdir(parents=True)
            for name, (relative, _) in MANUAL["FLUIDAUDIO_NOTICES"].items():
                source = REPO / "docs/licenses/native" / name
                shutil.copyfile(source, checkout / relative)
            state = {("rev-parse", "HEAD"): MANUAL["FLUIDAUDIO_REVISION"],
                     ("status", "--porcelain"): ""}

            def git(*args):
                self.assertEqual(args[:3], ("git", "-C", checkout))
                return state[args[3:]]

            with patch.dict(verify.__globals__, {"LIBRARIES": {}, "run": git}):
                files = verify(scratch, {}, "full")
                self.assertEqual(set(files), set(MANUAL["FLUIDAUDIO_NOTICES"]))
                self.assertEqual(verify(scratch, {}), {})
                state[("rev-parse", "HEAD")] = "0" * 40
                with self.assertRaisesRegex(ValueError, "locked revision"):
                    verify(scratch, {}, "full")
                state[("rev-parse", "HEAD")] = MANUAL["FLUIDAUDIO_REVISION"]
                state[("status", "--porcelain")] = " M LICENSE"
                with self.assertRaisesRegex(ValueError, "locked revision"):
                    verify(scratch, {}, "full")
                state[("status", "--porcelain")] = ""
                (checkout / "LICENSE").write_bytes(b"changed notice")
                with self.assertRaisesRegex(ValueError, "pinned notice"):
                    verify(scratch, {}, "full")

    def test_full_edition_link_map_requires_the_enhanced_modules(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            build, sdk, toolchain = (root / leaf for leaf in ("build", "sdk", "toolchain"))
            link_map = root / "Fleck.map"
            entries = [
                "linker synthesized", build / "MCP.build/MCP.o",
                build / "FleckEnhancedCandidateDependencies.build/Code.o",
                build / "FluidAudio.build/Code.o",
                build / "FastClusterWrapper.build/Code.o",
                build / "MachTaskSelfWrapper.build/Code.o",
                sdk / "usr/lib/libSystem.tbd",
            ]
            rows = "".join(f"[{i:3d}] {item}\n" for i, item in enumerate(entries))
            link_map.write_text("# Arch: arm64\n# Object files:\n" + rows + "# Sections:\n")
            required = ("MCP", *MANUAL["ENHANCED_MODULES"])
            MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, required)
            with self.assertRaisesRegex(ValueError, "missing expected"):
                MANUAL["check_link_maps"]([link_map], build, sdk, toolchain,
                                          (*required, "EventSource"))
            rows = "".join(f"[{i:3d}] {item}\n" for i, item in enumerate(entries[:-2]))
            link_map.write_text("# Arch: arm64\n# Object files:\n" + rows + "# Sections:\n")
            with self.assertRaisesRegex(ValueError, "missing expected"):
                MANUAL["check_link_maps"]([link_map], build, sdk, toolchain, required)

    def test_verify_bundle_passes_the_edition_to_the_size_gate(self):
        verify = MANUAL["verify_bundle"]
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp) / "Fleck 2.0.0 Build 10204.app"
            contents = app / "Contents"
            (contents / "MacOS").mkdir(parents=True)
            (contents / "SharedSupport").mkdir(parents=True)
            (contents / "MacOS/Fleck").write_bytes(b"fixture")
            (contents / "SharedSupport/fleck-agent").write_bytes(b"fixture")
            info = {"CFBundleIdentifier": "com.harryjin.fleck"}
            (contents / "Info.plist").write_bytes(plistlib.dumps(info))
            files = {p.relative_to(contents): MANUAL["digest"](p) for p in contents.rglob("*") if p.is_file()}
            calls = []

            def run(*args, env=None):
                calls.append(args)
                if args[:2] == ("/usr/bin/codesign", "--display"):
                    return "Signature=adhoc"
                return ""

            with patch.dict(verify.__globals__, {
                "run": run, "verify_executables": lambda *_: None,
            }):
                for edition in ("apple-speech", "full"):
                    calls.clear()
                    verify(app, info, files, Path("/sdk"), edition)
                    size_calls = [call for call in calls
                                  if call[0] == REPO / "Scripts/check-release-size.sh"]
                    self.assertEqual(size_calls, [(
                        REPO / "Scripts/check-release-size.sh",
                        *MANUAL["STABLE"]["release_size_arguments"](edition), app,
                    )])

    def test_build_rejects_the_opposite_edition_flag_and_missing_filing_model_source(self):
        build = MANUAL["build"]
        output = Path("/tmp")
        scratch = Path("/tmp/scratch")
        args = types.SimpleNamespace(edition="full", stage_sparkle=False,
                                     source_commit=COMMIT, ci_run=1)
        with patch.dict("os.environ", {"FLECK_APPLE_DICTATION_ONLY": "1"}, clear=True):
            with self.assertRaisesRegex(ValueError, "Apple Speech-only flag"):
                build(args, output, scratch)
        with patch.dict("os.environ", {}, clear=True), \
                patch.dict(build.__globals__, {
                    "FILING_SOURCE": Path("/nonexistent"), "VERSION": STABLE_FIXTURE_VERSION,
                    "IDENTITY": MANUAL["IDENTITY"] | {"product_version": stable_fixture_version},
                }):
            with self.assertRaisesRegex(ValueError, "filing model source"):
                build(args, output, scratch)
        args = types.SimpleNamespace(edition="apple-speech", stage_sparkle=False,
                                     source_commit=COMMIT, ci_run=1)
        with patch.dict("os.environ", {"FLECK_ENHANCED_CANDIDATE": "1"}, clear=True):
            with self.assertRaisesRegex(ValueError, "Enhanced graph flag"):
                build(args, output, scratch)

    def test_public_build_rejects_beta_before_checkout_or_ci_checks(self):
        build = MANUAL["build"]
        args = types.SimpleNamespace(edition="apple-speech", stage_sparkle=True,
                                     source_commit=COMMIT, ci_run=1)
        with patch.dict("os.environ", {}, clear=True), patch.dict(build.__globals__, {
            "VERSION": f"{STABLE_FIXTURE_VERSION}-beta.1",
            "IDENTITY": {"source_state": lambda *_: self.fail("accessed checkout")},
            "run": lambda *_: self.fail("ran external command"),
        }), self.assertRaisesRegex(ValueError, "unsuffixed stable VERSION"):
            build(args, Path("/unused"), Path("/unused"))

    def test_committed_filing_model_source_matches_the_pins(self):
        pins = (REPO / "Scripts/filing-models.SHA256SUMS").read_text().split()
        expected = {name[2:]: value for value, name in zip(pins[::2], pins[1::2])
                    if not name.endswith("/weights/weight.bin")}
        source = REPO / "Assets/FilingModelSource"
        actual = {path.relative_to(source).as_posix(): MANUAL["digest"](path)
                  for path in source.rglob("*") if path.is_file()}
        self.assertEqual(actual, expected)

    def test_split_symbols_saves_a_matching_dsym_before_stripping(self):
        split = MANUAL["split_symbols"]
        calls, uuid = [], "UUID: 00000000-0000-0000-0000-000000000000 (arm64) x"

        def run(*args, **_):
            calls.append(args[1])
            return uuid if args[1] == "dwarfdump" else ""

        with tempfile.TemporaryDirectory() as temporary, patch.dict(split.__globals__, {"run": run}):
            split((Path(temporary) / "Fleck",), Path(temporary) / "dSYM")
        self.assertEqual(calls, ["dsymutil", "dwarfdump", "dwarfdump", "strip"])

    def test_package_refuses_an_app_that_still_names_a_user_folder(self):
        check = STABLE["require_no_user_paths"]
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary)
            (app / "clean").write_bytes(b"/private/tmp/build")
            check(app)
            (app / "binary").write_bytes(b"\x00/Users/someone/build\x00")
            with self.assertRaisesRegex(ValueError, "binary"):
                check(app)

    def test_full_edition_build_resolves_the_enhanced_lockfile_and_stages_the_bundle(self):
        build = MANUAL["build"]
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            output = root / "output"
            output.mkdir()
            scratch = root / "scratch"
            scratch.mkdir()
            bin_dir = scratch / "build/arm64-apple-macosx/release"
            database = root / "database.json"
            database.write_text("{}\n")
            (root / "toolchain/usr/bin").mkdir(parents=True)
            (root / "toolchain/usr/bin/swiftc").write_text("")
            calls = []

            def run(*args, env=None):
                calls.append(args)
                if args[:2] == ("gh", "api"):
                    route = args[2]
                    if route.endswith("/jobs?per_page=100"):
                        return json.dumps({"jobs": [
                            {"name": name, "status": "completed", "conclusion": "success"}
                            for name in MANUAL["CHECKS"]]})
                    if route.endswith("/git/ref/heads/main"):
                        return json.dumps({"object": {"sha": COMMIT}})
                    return json.dumps({
                        "repository": {"id": 1310071245, "private": False},
                        "head_sha": COMMIT, "head_branch": "main", "workflow_id": 319343840,
                        "status": "completed", "conclusion": "success"})
                if args[:2] == ("xcrun", "--sdk"):
                    return "26.0" if args[3] == "--show-sdk-version" else str(root)
                if args[:2] == ("xcrun", "--find"):
                    return str(root / "toolchain/usr/bin/swiftc")
                if str(args[0]) == str(MANUAL["SCRIPTS"] / "resolve-enhanced-candidate.sh"):
                    self.assertFalse((scratch / "build").exists())
                    bin_dir.mkdir(parents=True)
                    (bin_dir / "Fleck").write_bytes(b"fixture")
                    (bin_dir / "fleck-agent").write_bytes(b"fixture")
                    bundle = bin_dir / "Fleck_FleckApp.bundle"
                    bundle.mkdir()
                    (bundle / "EnhancedModelManifest.json").write_text("{}\n")
                    (scratch / "bin-path").write_text(str(bin_dir) + "\n")
                    return ""
                return ""

            def archive(app, archive_path, info, files, sdk, edition):
                archive_path.write_bytes(b"zip")
                calls.append(("archive", edition))

            identity = {
                "source_state": lambda *_: (COMMIT, TREE),
                "DEFAULT_DATABASE": database,
                "allocate": lambda *_: (10204, BUILD_ID),
                "bundle_version": lambda number: "1.5.43",
                "product_version": stable_fixture_version,
                "IdentityError": MANUAL["IDENTITY"]["IdentityError"],
            }
            args = types.SimpleNamespace(edition="full", stage_sparkle=False,
                                         source_commit=COMMIT, ci_run=1,
                                         cleanup_engine=None, vocabulary_joint=None)
            with patch.dict("os.environ", {}, clear=True), patch.dict(build.__globals__, {
                "run": run, "VERSION": STABLE_FIXTURE_VERSION, "IDENTITY": identity,
                "split_symbols": lambda *_: None,
                "check_link_maps": lambda *_, **__: None,
                "verify_library_notices": lambda *_, **__: {},
                # the pinned engine and joint files are not in the repository
                "copy_cleanup_engine": lambda *_: None,
                "copy_cleanup_notices": lambda *_: None,
                "copy_vocabulary_joint": lambda *_: None,
                "verify_bundle": lambda *_, **__: None,
                "archive": archive,
            }):
                final = build(args, output, scratch)
            resolver_calls = [call for call in calls
                              if str(call[0]) == str(MANUAL["SCRIPTS"] / "resolve-enhanced-candidate.sh")]
            self.assertEqual(len(resolver_calls), 1)
            self.assertEqual(resolver_calls[0][1], str(scratch / "build"))
            script = Path(resolver_calls[0][2]).read_text()
            self.assertIn(f"--scratch-path {scratch / 'build'}", script)
            self.assertIn("--build-system native", script)
            self.assertIn("--product Fleck", script)
            self.assertIn("--product fleck-agent", script)
            self.assertIn("--show-bin-path", script)
            self.assertIn(("archive", "full"), calls)
            staged = final.parent / f"Fleck {STABLE_FIXTURE_VERSION} Build 10204.app/Contents/Resources"
            self.assertTrue((staged / "Fleck_FleckApp.bundle/EnhancedModelManifest.json").is_file())
            self.assertTrue((staged / "FilingModelSource/recipe.json").is_file())
            self.assertFalse((staged / "FilingModels").exists())

    def test_apple_speech_build_keeps_the_default_build_system(self):
        build = MANUAL["build"]
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            output = root / "output"
            output.mkdir()
            scratch = root / "scratch"
            scratch.mkdir()
            bin_dir = scratch / "arm64-apple-macosx/release"
            database = root / "database.json"
            database.write_text("{}\n")
            (root / "toolchain/usr/bin").mkdir(parents=True)
            (root / "toolchain/usr/bin/swiftc").write_text("")
            calls = []
            commands = []

            def run(*args, env=None):
                calls.append(args)
                if args[:2] == ("gh", "api"):
                    route = args[2]
                    if route.endswith("/jobs?per_page=100"):
                        return json.dumps({"jobs": [
                            {"name": name, "status": "completed", "conclusion": "success"}
                            for name in MANUAL["CHECKS"]]})
                    if route.endswith("/git/ref/heads/main"):
                        return json.dumps({"object": {"sha": COMMIT}})
                    return json.dumps({
                        "repository": {"id": 1310071245, "private": False},
                        "head_sha": COMMIT, "head_branch": "main", "workflow_id": 319343840,
                        "status": "completed", "conclusion": "success"})
                if args[:2] == ("xcrun", "--sdk"):
                    return "26.0" if args[3] == "--show-sdk-version" else str(root)
                if args[:2] == ("xcrun", "--find"):
                    return str(root / "toolchain/usr/bin/swiftc")
                return ""

            def fake_run(command, cwd=None, env=None, check=False):
                commands.append(command)
                if not bin_dir.exists():
                    bin_dir.mkdir(parents=True)
                    (bin_dir / "Fleck").write_bytes(b"fixture")
                    (bin_dir / "fleck-agent").write_bytes(b"fixture")

            def fake_check_output(command, cwd=None, env=None, text=False):
                commands.append(command)
                return str(bin_dir) + "\n"

            def archive(app, archive_path, info, files, sdk, edition):
                archive_path.write_bytes(b"zip")
                calls.append(("archive", edition))

            identity = {
                "source_state": lambda *_: (COMMIT, TREE),
                "DEFAULT_DATABASE": database,
                "allocate": lambda *_: (10204, BUILD_ID),
                "bundle_version": lambda number: "1.5.43",
                "product_version": stable_fixture_version,
                "IdentityError": MANUAL["IDENTITY"]["IdentityError"],
            }
            args = types.SimpleNamespace(edition="apple-speech", stage_sparkle=False,
                                         source_commit=COMMIT, ci_run=1)
            with patch.dict("os.environ", {}, clear=True), patch.dict(build.__globals__, {
                "run": run, "VERSION": STABLE_FIXTURE_VERSION, "IDENTITY": identity,
                "split_symbols": lambda *_: None,
                "check_link_maps": lambda *_, **__: None,
                "verify_library_notices": lambda *_, **__: {},
                "verify_bundle": lambda *_, **__: None,
                "archive": archive,
            }), patch.object(build.__globals__["subprocess"], "run", fake_run), \
                    patch.object(build.__globals__["subprocess"], "check_output", fake_check_output):
                final = build(args, output, scratch)
            self.assertEqual(len(commands), 3)
            for command in commands:
                self.assertNotIn("--build-system", command)
            self.assertIn(("archive", "apple-speech"), calls)
            staged = final.parent / f"Fleck {STABLE_FIXTURE_VERSION} Build 10204.app/Contents/Resources"
            self.assertFalse((staged / "Fleck_FleckApp.bundle").exists())


if __name__ == "__main__":
    unittest.main()
