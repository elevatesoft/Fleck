import base64
from pathlib import Path
import plistlib
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "Scripts/fleck-stable-update-package.py"
MODULE = runpy.run_path(str(SCRIPT))
KEY = base64.b64encode(bytes.fromhex(
    "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"
)).decode()


class StableUpdatePackagingTests(unittest.TestCase):
    def summary(self):
        return MODULE["release_summary"](
            "1.13.0",
            "# Fleck 1.13.0\n\n## In-app summary\n\n### Capture and write\n\n"
            "- One change & another\n- Another change\n\n## Fixes\n- Not in the app\n",
        )

    def stamp(self, **overrides):
        args = dict(
            version="1.13.0", source="a" * 40, tree="b" * 40, number=10204,
            build_id="730d6db4-a83b-4b29-ab77-2beb8a60ac8c", build_date="2026-11-30T15:00:00Z",
            public_key=KEY, team_id="AB12CD34EF",
        )
        return MODULE["stable_stamp"](**(args | overrides))

    def test_stable_mode_refuses_missing_signing_inputs_before_packaging(self):
        for mode in ("stamp", "package"):
            with self.subTest(mode=mode):
                process = subprocess.run(
                    [sys.executable, str(SCRIPT), mode, "--app", "unused"],
                    capture_output=True, text=True, check=False,
                )
                self.assertNotEqual(0, process.returncode)
                self.assertIn("--public-key", process.stderr)
                self.assertIn("--team-id", process.stderr)

    def test_stable_stamp_uses_public_provenance_and_default_off_policy(self):
        info = self.stamp()
        self.assertEqual("public-stable", info["FleckBuildFlavor"])
        self.assertEqual("1.13.0", info["CFBundleShortVersionString"])
        self.assertEqual("2.2.3", info["CFBundleVersion"])
        self.assertEqual("https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml",
                         info["SUFeedURL"])
        self.assertIs(info["FleckDevelopmentAccess"], False)
        self.assertIs(info["SUEnableAutomaticChecks"], False)
        self.assertIs(info["SUAutomaticallyUpdate"], False)
        self.assertIs(info["SURequireSignedFeed"], True)
        self.assertIs(info["SUVerifyUpdateBeforeExtraction"], True)
        self.assertEqual(0, info["SUSignedFeedFailureExpirationInterval"])
        self.assertFalse(MODULE["PRIVATE_FIELDS"].intersection(info))

    def test_stable_stamp_rejects_bad_inputs(self):
        for fields in (
            {"public_key": ""}, {"public_key": KEY + "="}, {"team_id": ""},
            {"version": "1.13.0-beta.1"}, {"version": "01.13.0"},
            {"source": "a" * 39}, {"number": 0}, {"number": 99_990_001},
            {"build_id": "not-a-uuid"}, {"build_date": "2026-11-30T15:00:00-08:00"},
        ):
            with self.subTest(fields=fields):
                with self.assertRaises(ValueError):
                    self.stamp(**fields)

    def test_public_plist_does_not_admit_private_or_transport_overrides(self):
        valid = dict(CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck",
                     FleckAppleDictationOnly=True)
        MODULE["validate_public_plist"](valid)
        for key, value in (
            ("CFBundleIdentifier", "com.example.preview"), ("FleckAppleDictationOnly", False),
            ("FleckAppleDictationOnly", 1), ("FleckBaselineRecordID", "private"),
            ("SUPublicDSAKey", "legacy"), ("NSAppTransportSecurity", {}),
        ):
            with self.subTest(key=key):
                with self.assertRaises(ValueError):
                    MODULE["validate_public_plist"](valid | {key: value})

    def test_tracked_bundle_has_policy_but_no_production_configuration(self):
        info = plistlib.loads((REPO / "Sources/FleckApp/Info.plist").read_bytes())
        self.assertNotIn("SUFeedURL", info)
        self.assertNotIn("SUPublicEDKey", info)
        for key, value in MODULE["POLICY"].items():
            self.assertIs(type(info[key]), type(value))
            self.assertEqual(info[key], value)

    def test_sparkle_linkage_requires_a_single_app_relative_dependency(self):
        check = MODULE["validate_sparkle_linkage"]
        expected = "@executable_path/../Frameworks/Sparkle.framework/Versions/B/Sparkle"

        def linkage(*names):
            return "/stage/Fleck:\n" + "\n".join(
                f"\t{name} (compatibility version 1.0.0, current version 2.10.0)" for name in names
            )

        check(linkage(expected, "/usr/lib/libSystem.B.dylib"))
        for names in (
            ("/build cache/Sparkle.framework/Versions/B/Sparkle",),
            ("@rpath/Sparkle.framework/Versions/B/Sparkle",),
            (expected, "/build cache/Sparkle.framework/Versions/B/Sparkle"),
            ("/usr/lib/libSystem.B.dylib",),
        ):
            with self.subTest(names=names):
                with self.assertRaises(ValueError):
                    check(linkage(*names))

    def test_versioned_markdown_has_one_bounded_plain_text_summary(self):
        self.assertEqual(self.summary(), {
            "version": "1.13.0", "title": "Capture and write",
            "bullets": ["One change & another", "Another change"],
        })
        for section in (
            "", "## in-app summary\n### Title\n- Valid",
            "## In-app summary\n### Title\n- Only\n## In-app summary\n### More\n- Other",
            "## In-app summary\n### Title\n- [link](https://example.invalid)",
            "## In-app summary\n### Title\n- One\n- Two\n- Three\n- Four",
            "## In-app summary\n### Title\n- First line\n  Second line",
            "## In-app summary\n### Title\n- " + "a" * 241,
        ):
            with self.subTest(section=section), self.assertRaises(ValueError):
                MODULE["release_summary"]("1.13.0", section)

    def test_notes_only_admits_only_public_stages_and_never_restamps_plist(self):
        main = MODULE["main"]
        commit = "a" * 40
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)
            notes = repo / "docs/release-notes/1.13.0.md"
            notes.parent.mkdir(parents=True)
            notes.write_text("## In-app summary\n### Release\n- A change\n")
            (repo / "VERSION").write_text("1.13.0\n")
            app = repo / "Fleck 1.13.0 Build 10204.app"
            resource = app / MODULE["NOTES_PATH"]
            resource.parent.mkdir(parents=True)
            plist = app / "Contents/Info.plist"
            public_info = dict(
                CFBundleIdentifier="com.harryjin.fleck", CFBundleExecutable="Fleck",
                FleckAppleDictationOnly=True, CFBundleShortVersionString="1.13.0",
                FleckVersion="1.13.0", CFBundleVersion="2.2.3", FleckBuildFlavor="public-stable",
            )
            commands = {
                ("rev-parse", "HEAD"): commit,
                ("rev-parse", "refs/remotes/origin/main"): commit,
                ("status", "--porcelain"): "",
                ("remote", "get-url", "origin"): "https://github.com/elevatesoft/Fleck.git",
                ("rev-parse", "HEAD^{tree}"): "b" * 40,
            }
            argv = [str(SCRIPT), "stamp-notes", "--app", str(app),
                    "--source-commit", commit, "--build-number", "10204"]
            with patch.object(sys, "argv", argv), patch.dict(main.__globals__, {
                "SCRIPTS": repo / "Scripts", "run": lambda *args: commands[args[3:]],
            }):
                for overrides in (
                    {"FleckDevelopmentAccess": True}, {"FleckDevelopmentAccess": "false"},
                    {"FleckDevelopmentAccess": 0}, {"SUPublicEDKey": KEY},
                    {"SUFeedURL": "https://example.invalid/feed"},
                ):
                    with self.subTest(overrides=overrides):
                        resource.unlink(missing_ok=True)
                        before = plistlib.dumps(public_info | overrides)
                        plist.write_bytes(before)
                        with self.assertRaises(ValueError):
                            main()
                        self.assertFalse(resource.exists())
                        self.assertEqual(before, plist.read_bytes())
                for overrides in ({}, {"FleckDevelopmentAccess": False}):
                    before = plistlib.dumps(public_info | overrides)
                    plist.write_bytes(before)
                    main()
                    self.assertTrue(resource.exists())
                    self.assertEqual(before, plist.read_bytes())
                    resource.unlink()

    def test_summary_is_immutable_and_verified_against_source(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Synthetic.app"
            resource = app / MODULE["NOTES_PATH"]
            resource.parent.mkdir(parents=True)
            summary = self.summary()
            with self.assertRaisesRegex(ValueError, "missing or mismatched"):
                MODULE["validate_summary"](app, summary)
            (app / "Contents/_CodeSignature").mkdir()
            with self.assertRaisesRegex(ValueError, "unsigned stage"):
                MODULE["write_summary"](app, summary)
            (app / "Contents/_CodeSignature").rmdir()
            MODULE["write_summary"](app, summary)
            MODULE["validate_summary"](app, summary)
            with self.assertRaises(FileExistsError):
                MODULE["write_summary"](app, summary)
            resource.write_text("{}")
            with self.assertRaisesRegex(ValueError, "missing or mismatched"):
                MODULE["validate_summary"](app, summary)

    @unittest.skipUnless(sys.platform == "darwin", "uses the macOS archive tool")
    def test_package_preserves_local_name_and_reports_exact_tagged_asset(self):
        package = MODULE["package"]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "Fleck 1.13.0 Build 10204"
            app = output / (output.name + ".app")
            (app / "Contents/Resources").mkdir(parents=True)
            summary = self.summary()
            MODULE["write_summary"](app, summary)
            with patch.dict(package.__globals__, {"validate_signed_app": lambda *_: None}):
                receipt = package(app, output, self.stamp(), "AB12CD34EF", output.name, summary)
                with self.assertRaisesRegex(ValueError, "refusing to overwrite"):
                    package(app, output, self.stamp(), "AB12CD34EF", output.name, summary)
            archive = output / "Fleck 1.13.0 Build 10204-arm64.zip"
            self.assertEqual(archive.stat().st_size, receipt["length"])
            self.assertEqual(
                "https://github.com/elevatesoft/Fleck/releases/download/"
                "v1.13.0/Fleck.1.13.0.Build.10204-arm64.zip", receipt["assetURL"],
            )
            self.assertEqual({
                "fleck:summaryTitle": "Capture and write",
                "fleck:summary1": "One change & another",
                "fleck:summary2": "Another change",
            }, receipt["appcastSummary"])


if __name__ == "__main__":
    unittest.main()
