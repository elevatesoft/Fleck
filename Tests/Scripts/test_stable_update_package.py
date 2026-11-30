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

    @unittest.skipUnless(sys.platform == "darwin", "uses the macOS archive tool")
    def test_package_preserves_local_name_and_reports_exact_tagged_asset(self):
        package = MODULE["package"]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "Fleck 1.13.0 Build 10204"
            app = output / (output.name + ".app")
            app.mkdir(parents=True)
            (app / "synthetic.txt").write_text("fixture")
            with patch.dict(package.__globals__, {"validate_signed_app": lambda *_: None}):
                receipt = package(app, output, self.stamp(), "AB12CD34EF", output.name)
                with self.assertRaisesRegex(ValueError, "refusing to overwrite"):
                    package(app, output, self.stamp(), "AB12CD34EF", output.name)
            archive = output / "Fleck 1.13.0 Build 10204-arm64.zip"
            self.assertEqual(archive.stat().st_size, receipt["length"])
            self.assertEqual(
                "https://github.com/elevatesoft/Fleck/releases/download/"
                "v1.13.0/Fleck.1.13.0.Build.10204-arm64.zip", receipt["assetURL"],
            )


if __name__ == "__main__":
    unittest.main()
